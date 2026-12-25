import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooS2Arm

extension S2ArmBuilder {
    /// Its events go to a file it names, so they get a descriptor of their own that is this process's
    /// pipe; the same words for a person to read are dropped.
    private static let start = #"exec 9>&1 >/dev/null; exec "$BASH" "$@" --events /dev/fd/9"#

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let app: S2ArmApp, output = job.workFolder.appending(path: "out", directoryHint: .isDirectory)
        do throws(Reason) {
            guard job.codeMods.isEmpty else { throw Reason.unsupported.with(["mods": "code"]) }
            if let setting = job.manifest.options.keys.sorted().first { throw Reason.unsupported.with(["setting": setting.rawValue]) }
            app = try await releases.app(job.manifest.engineCommit)
            for folder in ["out", "tmp", "run"] {
                let folder = job.workFolder.appending(path: folder, directoryHint: .isDirectory)
                try FileCloner.remove(folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "work")
            }
        } catch {
            throw EngineFailure(step: "prepare", logTail: [], reason: error)
        }
        let run = try await ScriptRun.run(
            python: app.runtime.appending(path: "bin/bash").path,
            arguments: ["-c", Self.start, "s2arm", app.script.path, job.packageFolder.path, "--keys", config.keys, "--fonts", app.resources.appending(path: "Fonts").path, "--title-id", job.manifest.title.rawValue, "--out", output.path, "--target", "mac", "--sign", "adhoc"],
            in: app.engine, environment: app.environment(developer: job.toolchain.developer, work: job.workFolder), progress: S2ArmProgress(), events: events
        )
        let packing = ContinuousClock.now
        events(S2ArmProgress.packing)
        do throws(Reason) {
            let made = try MadeGame(output: output)
            let build = try made.gameBuild()
            let parts = try made.parts(engine: app.host, in: job.outputFolder)
            for folder in ["out", "tmp", "run"] { try FileCloner.remove(job.workFolder.appending(path: folder)) }
            events(.stepEnded(StepOutcome(name: "packing", ok: true, summary: "", elapsed: ContinuousClock.now - packing)))
            return EngineOutput(gameBuild: build, parts: parts)
        } catch {
            throw EngineFailure(step: "packing", logTail: run.tail, reason: error)
        }
    }
}

/// The game folder the engine made, which its host program is started with.
struct MadeGame {
    static let shaders = "shaders"
    /// Raised when the parts made of the same engine output change, so a finished build isn't handed out
    /// in the old form.
    static let packing = "3"

    private static let buildOnly: Set<String> = ["seed.txt", "pkg", "build", "extract"]
    private static let buildID = 0x40..<0x50

    private let root: URL

    init(output: URL) throws(Reason) {
        do {
            root = URL(filePath: try String(contentsOf: output.appending(path: "logs/mac_root.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), directoryHint: .isDirectory)
        } catch {
            throw Reason(error)
        }
    }

    /// The main module's build id, from its header, as mods name a build.
    func gameBuild() throws(Reason) -> GameBuildID {
        do {
            let file = try FileHandle(forReadingFrom: root.appending(path: "exefs/main"))
            defer { try? file.close() }
            guard let header = try file.read(upToCount: Self.buildID.upperBound), header.count == Self.buildID.upperBound, header.starts(with: Data("NSO0".utf8)) else {
                throw Reason.malformed.with(["file": "main"])
            }
            return GameBuildID(header[Self.buildID].map { String(format: "%02x", $0) }.joined())
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason(error)
        }
    }

    func parts(engine: URL, in folder: URL) throws(Reason) -> [EnginePart] {
        let manager = FileManager.default
        let game = folder.appending(path: "game", directoryHint: .isDirectory), shaders = folder.appending(path: "shaders", directoryHint: .isDirectory)
        do {
            try fillLinks()
            for name in try manager.contentsOfDirectory(atPath: root.path) where Self.buildOnly.contains(name) || name.hasPrefix(".") || name.hasSuffix(".log") {
                try manager.removeItem(at: root.appending(path: name))
            }
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.moveItem(at: root, to: game)
            try manager.moveItem(at: game.appending(path: Self.shaders), to: shaders)
            try PipelineArchives.pack(in: shaders)
        } catch {
            throw Reason(error)
        }
        let program = folder.appending(path: "engine.tar")
        try FolderArchive.write(engine, to: program)
        return try [EnginePart(role: .code, file: program, path: S2ArmGame.app, isArchive: true)]
            + FolderParts.split(game, as: S2ArmGame.game, role: .code, bigFiles: .gameData, into: folder.appending(path: "parts/game"))
            + FolderParts.split(shaders, as: "\(S2ArmGame.game)/\(Self.shaders)", role: .shaderLibrary, bigFiles: .shaderLibrary, into: folder.appending(path: "parts/shaders"))
    }

    /// It links to what it unpacked elsewhere, such as DLC, which stays behind.
    private func fillLinks() throws {
        let manager = FileManager.default
        while true {
            let links = try manager.subpathsOfDirectory(atPath: root.path).map { root.appending(path: $0) }.filter {
                try manager.attributesOfItem(atPath: $0.path)[.type] as? FileAttributeType == .typeSymbolicLink
            }
            if links.isEmpty { return }
            for link in links {
                let source = link.resolvingSymlinksInPath()
                try manager.removeItem(at: link)
                try manager.copyItem(at: source, to: link)
            }
        }
    }
}
