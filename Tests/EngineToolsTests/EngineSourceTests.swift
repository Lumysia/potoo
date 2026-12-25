import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Testing

struct EngineSourceTests {
    private struct Bench {
        let root = FileManager.default.temporaryDirectory.appending(path: "engine-source-\(UUID().uuidString)")
        let environment: ToolEnvironment
        let uv: Download
        let commit: String
        var log: URL { root.appending(path: "uv.log") }
        var programs: URL { root.appending(path: "programs") }

        init() async throws {
            let git = ToolEnvironment(path: "/usr/bin:/bin")
            environment = ToolEnvironment(path: "/usr/bin:/bin:\(root.appending(path: "programs").path)")
            let origin = root.appending(path: "origin"), release = root.appending(path: "uv-release")
            for folder in [origin.appending(path: "scripts"), release, root.appending(path: "programs")] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Data("build".utf8).write(to: origin.appending(path: "scripts/build.py"))
            for arguments in [["init", "--quiet"], ["add", "."], ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "first"]] {
                _ = try await Tool.output("/usr/bin/git", ["-C", origin.path] + arguments, environment: git)
            }
            commit = String(try await Tool.output("/usr/bin/git", ["-C", origin.path, "rev-parse", "HEAD"], environment: git).prefix(9))
            let script = """
            #!/bin/sh
            echo "$@" >> "\(root.appending(path: "uv.log").path)"
            [ "$1" = venv ] || exit 0
            for folder in "$@"; do :; done
            mkdir -p "$folder/bin" && touch "$folder/bin/python3"
            """
            try Data(script.utf8).write(to: release.appending(path: "uv"))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: release.appending(path: "uv").path)
            let archive = root.appending(path: "uv.tar.gz")
            _ = try await Tool.output("/usr/bin/tar", ["-czf", archive.path, "-C", root.path, "uv-release"], environment: git)
            uv = Download(url: archive.absoluteString, sha256: try .sha256(ofFile: archive))
        }

        func python(_ packages: [String], uv: Download? = nil) -> PythonEnvironment {
            PythonEnvironment(engine: "test", version: "3.13", packages: packages, tools: root.appending(path: "tools"), uv: uv ?? self.uv)
        }

        func checkouts(_ python: PythonEnvironment, programs: [String: String] = [:]) -> EngineCheckouts {
            let source = EngineSource(origin: root.appending(path: "origin").absoluteString, python: python, programs: programs)
            return EngineCheckouts(repository: root.appending(path: "clone").path, folder: root.appending(path: "engines"), holds: "scripts", environment: environment, source: source)
        }

        func asked() throws -> [String] {
            try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map { String($0.split(separator: " ")[0]) }
        }
    }

    @Test func anEngineNobodySetUpGetsItsPythonAndItsSourceOnce() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        let python = bench.python(["lz4==4.4.5"]), checkouts = bench.checkouts(python)
        #expect(checkouts.existing(bench.commit) == nil && !python.isReady)
        let folder = try await checkouts.checkout(bench.commit)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "scripts/build.py").path))
        #expect(checkouts.existing(bench.commit) == folder && python.isReady)
        _ = try await checkouts.checkout(bench.commit)
        #expect(try bench.asked() == ["venv", "pip"])

        let later = bench.checkouts(bench.python(["lz4==5.0.0"]))
        #expect(later.existing(bench.commit) == nil)
        #expect(try await later.checkout(bench.commit) == folder)
        #expect(try bench.asked() == ["venv", "pip", "venv", "pip"])
    }

    @Test func whatHomebrewHasToGiveIsNamedBeforeAnythingIsFetched() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        let checkouts = bench.checkouts(bench.python([]), programs: ["shaderc-tool": "shaders", "packer": "packer"])
        await #expect(throws: Reason.engineProgramsMissing.with(["formulas": "packer shaders"])) { try await checkouts.checkout(bench.commit) }
        #expect(!FileManager.default.fileExists(atPath: bench.root.appending(path: "tools").path))
        for name in ["shaderc-tool", "packer"] {
            let program = bench.programs.appending(path: name)
            try Data().write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        _ = try await checkouts.checkout(bench.commit)
    }

    @Test func aDownloadThatIsNotTheReleasedOneIsRefused() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        let python = bench.python([], uv: Download(url: bench.uv.url, sha256: .sha256(of: Data("other".utf8))))
        await #expect(throws: Reason.damagedFile.with(["file": "uv.tar.gz"])) { try await python.prepare(path: bench.environment.path) }
        let error = await #expect(throws: Reason.self) { try await bench.checkouts(python).checkout(bench.commit) }
        #expect(error?.code == Reason.engineVersionMissing.code && !python.isReady)
    }
}
