import EngineReleases
@testable import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Synchronization
import Testing

struct EngineSourceTests {
    private struct Bench {
        let root = FileManager.default.temporaryDirectory.appending(path: "engine-source-\(UUID().uuidString)")
        let environment: ToolEnvironment
        let uv: FetchedTool
        let commit: String
        var tools: URL { root.appending(path: "tools") }
        var log: URL { root.appending(path: "asked.log") }

        init() async throws {
            let git = ToolEnvironment(path: "/usr/bin:/bin")
            environment = git
            let origin = root.appending(path: "origin")
            try FileManager.default.createDirectory(at: origin.appending(path: "scripts"), withIntermediateDirectories: true)
            try Data("build".utf8).write(to: origin.appending(path: "scripts/build.py"))
            for arguments in [["init", "--quiet"], ["add", "."], ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "first"]] {
                _ = try await Tool.output("/usr/bin/git", ["-C", origin.path] + arguments, environment: git)
            }
            commit = String(try await Tool.output("/usr/bin/git", ["-C", origin.path, "rev-parse", "HEAD"], environment: git).prefix(9))
            uv = try await Self.release("uv", in: root, """
            echo "$@" >> "\(root.appending(path: "asked.log").path)"
            [ "$1" = venv ] || exit 0
            for folder in "$@"; do :; done
            mkdir -p "$folder/bin" && touch "$folder/bin/python3"
            """)
        }

        static func release(_ name: String, in root: URL, _ script: String) async throws -> FetchedTool {
            let folder = root.appending(path: "\(name)-release/bin"), archive = root.appending(path: "\(name).tar.gz")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("#!/bin/sh\n\(script)".utf8).write(to: folder.appending(path: name))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: name).path)
            _ = try await Tool.output("/usr/bin/tar", ["-czf", archive.path, "-C", root.path, "\(name)-release"], environment: ToolEnvironment(path: "/usr/bin:/bin"))
            return FetchedTool(name: name, download: Download(url: archive.absoluteString, sha256: try .sha256(ofFile: archive)), program: "bin/\(name)", isInFolder: true)
        }

        func programs(_ packages: [Download], releases: [FetchedTool] = []) async throws -> EnginePrograms {
            let micromamba = try await Self.release("micromamba", in: root, """
            echo "$1 $HOME" >> "\(log.path)"
            while [ $# -gt 1 ]; do
              case "$1" in --prefix) prefix="$2" ;; --file) list="$2" ;; esac
              shift
            done
            [ ! -e "$prefix" ] || exit 1
            mkdir -p "$prefix/bin" && cp "$list" "$prefix/bin/packed"
            """)
            return EnginePrograms(engine: "test", packages: packages, releases: releases, tools: tools, micromamba: micromamba)
        }

        func python(_ packages: [String], uv: FetchedTool? = nil) -> PythonEnvironment {
            PythonEnvironment(engine: "test", version: "3.13", packages: packages, tools: tools, uv: uv ?? self.uv)
        }

        func checkouts(_ python: PythonEnvironment, programs: EnginePrograms? = nil) -> EngineCheckouts {
            let source = EngineSource(origin: root.appending(path: "origin").absoluteString, toolset: EngineToolset(python: python, programs: programs))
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

    @Test func aHostKnowsHowMuchOfAnEngineItStillHasToGet() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        let origin = bench.root.appending(path: "origin")
        for option in ["uploadpack.allowFilter", "uploadpack.allowAnySHA1InWant"] { _ = try await Tool.output("/usr/bin/git", ["-C", origin.path, "config", option, "true"], environment: bench.environment) }
        let commit = try await Tool.output("/usr/bin/git", ["-C", origin.path, "rev-parse", "HEAD"], environment: bench.environment)
        var uv = bench.uv
        uv.download.bytes = 30
        let heard = Mutex<(begins: [Int64?], arrived: Int64)>(([], 0))
        func check(_ packages: [String], in folder: String) async throws {
            let sizes = PythonEnvironment.Sizes(interpreter: 200, packages: ["lz4": 7, "nsz": 5])
            let python = PythonEnvironment(engine: "test", version: "3.13", packages: packages, sizes: sizes, tools: bench.tools, uv: uv)
            let source = EngineSource(origin: origin.absoluteString, toolset: EngineToolset(python: python), files: [commit: EngineRelease.Source(files: 1, bytes: 1000)])
            let checkouts = EngineCheckouts(repository: bench.root.appending(path: "clone").path, folder: bench.root.appending(path: folder), holds: "scripts", environment: bench.environment, source: source)
            heard.withLock { $0 = ([], 0) }
            let report: @Sendable (EngineFetch.News) async -> Void = { news in
                heard.withLock { heard in
                    switch news {
                    case .begins(let total): (heard.begins, heard.arrived) = (heard.begins + [total], 0)
                    case .arrived(let bytes, _): heard.arrived += bytes
                    }
                }
            }
            _ = try await EngineFetch.$report.withValue(report) { try await checkouts.checkout(commit) }
        }
        try await check(["lz4==4.4.5 --hash=sha256:00"], in: "engines")
        #expect(heard.withLock { $0.begins == [1237] && $0.arrived == 1237 })
        try FileManager.default.createDirectory(at: bench.tools.appending(path: "python/cpython-3.13.9-macos"), withIntermediateDirectories: true)
        try await check(["lz4==4.4.5 --hash=sha256:00", "nsz==5.0.0 --hash=sha256:01"], in: "others")
        #expect(heard.withLock { $0.begins == [5] && $0.arrived == 5 })
    }

    @Test func theProgramsAnEngineStartsAreBroughtByTheHost() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        let package = Download(url: "https://example.com/packer-1.conda", sha256: .sha256(of: Data("packer 1".utf8)))
        let packer = try await Bench.release("projects", in: bench.root, "echo made")
        let programs = try await bench.programs([package], releases: [packer]), checkouts = bench.checkouts(bench.python([]), programs: programs)
        #expect(!programs.isReady)
        _ = try await checkouts.checkout(bench.commit)
        #expect(programs.isReady && checkouts.existing(bench.commit) != nil)
        #expect(try String(contentsOf: bench.log, encoding: .utf8).contains("create \(bench.tools.path)/"))

        let environment = programs.adding(to: ToolEnvironment(path: "/usr/bin:/bin", variables: ["DEVELOPER_DIR": "/Xcode"]))
        #expect(environment.variables["DEVELOPER_DIR"] == "/Xcode")
        #expect(environment.variables["DYLD_FALLBACK_LIBRARY_PATH"]?.hasPrefix(bench.tools.path) == true)
        #expect(try await Tool.output("/usr/bin/env", ["projects"], environment: environment) == "made")
        let packed = try await Tool.output("/bin/sh", ["-c", "cat \"$(echo $PATH | cut -d: -f1)/packed\""], environment: environment)
        #expect(packed == "@EXPLICIT\n\(package.url)#\(package.sha256.rawValue)")

        let newer = Download(url: "https://example.com/packer-2.conda", sha256: .sha256(of: Data("packer 2".utf8)))
        let later = try await bench.checkouts(bench.python([]), programs: bench.programs([newer], releases: [packer]))
        #expect(later.existing(bench.commit) == nil)
        _ = try await later.checkout(bench.commit)
        #expect(later.existing(bench.commit) != nil)
        #expect(try bench.asked() == ["create", "venv", "create"])
    }

    @Test func aLibraryNobodyPublishesIsCompiledOnceFromItsSource() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        let source = try await Bench.release("part.c", in: bench.root, "")
        let compiler = bench.root.appending(path: "compiler.sh")
        try Data("""
        echo "compile $@" >> "\(bench.log.path)"
        while [ "$1" != -o ]; do shift; done
        echo made > "$2"
        """.utf8).write(to: compiler)
        let programs = EnginePrograms(engine: "test", packages: [], libraries: [CompiledLibrary(name: "libpart", source: source, folders: ["bin"], flags: ["-DOLD"])], tools: bench.tools, micromamba: bench.uv)
        let library = URL(filePath: try #require(programs.adding(to: bench.environment).variables["DYLD_FALLBACK_LIBRARY_PATH"]?.split(separator: ":").first.map(String.init))).appending(path: "libpart.dylib")
        #expect(!programs.isReady)
        try await programs.prepare(bench.environment)
        #expect(programs.isReady && !FileManager.default.fileExists(atPath: library.path))
        for _ in 1...2 { try await programs.compile(with: ["/bin/sh", compiler.path], environment: bench.environment) }
        #expect(FileManager.default.fileExists(atPath: library.path))
        let compiled = try String(contentsOf: bench.log, encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("compile") }
        #expect(compiled.count == 1 && compiled[0].contains("-DOLD") && compiled[0].hasSuffix("bin/part.c"))
    }

    @Test func aDownloadThatIsNotTheReleasedOneIsRefused() async throws {
        let bench = try await Bench()
        defer { try? FileManager.default.removeItem(at: bench.root) }
        var other = bench.uv
        other.download.sha256 = .sha256(of: Data("other".utf8))
        let python = bench.python([], uv: other)
        await #expect(throws: Reason.damagedFile.with(["file": "uv.tar.gz"])) { try await python.prepare(path: bench.environment.path) }
        let error = await #expect(throws: Reason.self) { try await bench.checkouts(python).checkout(bench.commit) }
        #expect(error?.code == Reason.engineVersionMissing.code && !python.isReady)
    }
}
