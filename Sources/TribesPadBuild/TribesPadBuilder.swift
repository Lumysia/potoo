import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooParts
import PotooPC
import PotooTribesPad

/// Builds Tribes 2 for a Mac out of its publisher's installer. The port's own script does the work,
/// with the tools it takes from Homebrew.
public struct TribesPadBuilder: EngineBuilder {
    public static let id: EngineID = .tribesPad
    public let packageFormats = Set<PackageFormat>([.pcInstaller])

    public let traits = EngineTraits(engine: id, name: "TribesPad", targets: [EngineTarget(device: .mac, minimumOS: OSVersion(26))], buildsOn: [.macOS])

    private let config: TribesPadConfig
    private let releases: ReleasedEngines
    private let xcodes: Xcodes
    private let homebrew: String

    /// `tools` is where the port is built, since its folder's path may not have a space in it.
    public init(config: TribesPadConfig, tools: HostTools, xcodes: Xcodes = Xcodes()) {
        self.init(config: config, tools: tools, xcodes: xcodes, homebrew: TribesPadConfig.homebrew)
    }

    init(config: TribesPadConfig, tools: HostTools, xcodes: Xcodes, homebrew: String) {
        self.config = config
        self.xcodes = xcodes
        self.homebrew = homebrew
        releases = ReleasedEngines(config.releases, in: tools.engines.appending(path: "tribespad"), named: "source", environment: TribesPadConfig.unpacking) { archive, folder throws(Reason) in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "engine")
            _ = try await Tool.output("/usr/bin/env", ["tar", "-xzf", archive.path, "-C", folder.path], environment: TribesPadConfig.unpacking)
        }
    }

    public func isGame(_ application: URL) -> Bool { false }

    public func isReady(_ commit: String) -> Bool { releases.existing(commit) != nil }

    public func prepare(_ commit: String) async throws(Reason) { _ = try await releases.engine(commit) }

    public func remove(_ commit: String) async throws(Reason) { try await releases.remove(commit) }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        if config.built?[manifest.engineCommit] != nil { return Toolchain(["app": "built elsewhere"]) }
        return try await XcodeFacts.toolchain(of: xcode(at: manifest.engineCommit), sdk: "macosx", path: "/usr/bin:/bin:/usr/sbin:/sbin")
    }

    public func compiler(at commit: String) async throws(Reason) -> Compiler? {
        config.built?[commit] == nil ? try await xcode(at: commit).compiler : nil
    }

    private func xcode(at commit: String) async throws(Reason) -> Xcode {
        try await xcodes.pick(for: commit) { TribesPadSource.verdict(on: $0.compiler.version) }
    }

    public func combines(_ packages: [PackageFormat], layered: Bool, at commit: String) -> Bool { packages.count == 1 }

    public func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?] {
        let source = try await source(commit)
        var found: [SourceDescription?] = []
        for file in files {
            found.append(try source.isInstaller(file.url) ? source.description(in: control) : nil)
        }
        return found
    }

    public func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        try await GamePlatform.pc.art(kind, of: title, to: file)
    }

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let port: TribesPadSource, app: URL, commit = job.manifest.engineCommit
        do throws(Reason) {
            guard job.codeMods.isEmpty else { throw Reason.unsupported.with(["mods": "code"]) }
            if let setting = job.manifest.options.keys.sorted().first { throw Reason.unsupported.with(["setting": setting.rawValue]) }
            port = try await source(commit)
            try prepare(port, with: job)
        } catch {
            throw EngineFailure(step: "prepare", logTail: [], reason: error)
        }
        let work = port.work
        defer { try? FileCloner.remove(work.folder) }
        var tail: [String] = []
        if let built = config.built?[commit] {
            app = URL(filePath: built, directoryHint: .isDirectory)
        } else {
            tail = try await ScriptRun.run(python: "/bin/bash", arguments: ["scripts/build-tribespad.sh", "--platform", "macos", "--games", "tribes2", "--no-zip"], in: work.folder, environment: environment(job, home: work.home), progress: TribesPadProgress(), events: events).tail
            app = work.app
        }
        let packing = ContinuousClock.now
        events(TribesPadProgress.startedPacking)
        do throws(Reason) {
            let kept = job.outputFolder.appending(path: TribesPadGame.app, directoryHint: .isDirectory)
            try copy(app, to: kept)
            let parts = try FolderParts.split(kept, as: TribesPadGame.app, role: .code, bigFiles: .gameData, into: job.outputFolder.appending(path: "parts", directoryHint: .isDirectory))
            events(.stepEnded(StepOutcome(name: "packing", ok: true, summary: "", elapsed: ContinuousClock.now - packing)))
            return EngineOutput(gameBuild: GameBuildID("tribes2-\(job.manifest.base.rawValue.split(separator: ":").last?.prefix(12) ?? "")"), parts: parts)
        } catch {
            throw EngineFailure(step: "packing", logTail: tail, reason: error)
        }
    }

    private func prepare(_ port: TribesPadSource, with job: EngineJob) throws(Reason) {
        let files = (try? FileManager.default.contentsOfDirectory(at: job.packageFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        guard files.count == 1, job.manifest.title == TribesPadGame.title, try port.isInstaller(files[0].resolvingSymlinksInPath()) else { throw Reason.malformed.with(["source": job.manifest.base.rawValue]) }
        for folder in [job.workFolder, job.outputFolder] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "output") }
        guard config.built?[job.manifest.engineCommit] == nil else { return }
        let missing = try port.missingTools(in: homebrew)
        guard missing.isEmpty else { throw Reason.hostToolsNeeded.with(["tools": missing.joined(separator: " ")]) }
        try FileCloner.remove(port.work.folder)
        do throws(Reason) {
            try FileCloner.clone(port.folder, to: port.work.folder)
            try port.work.lay(files[0])
        } catch {
            try? FileCloner.remove(port.work.folder)
            throw error
        }
    }

    private func environment(_ job: EngineJob, home: URL) -> ToolEnvironment {
        var variables = ["HOME": home.path]
        variables["DEVELOPER_DIR"] = job.toolchain.developer
        return ToolEnvironment(path: "\(homebrew)/bin:/usr/bin:/bin:/usr/sbin:/sbin", variables: variables)
    }

    private func copy(_ app: URL, to place: URL) throws(Reason) {
        do {
            try FileManager.default.copyItem(at: app, to: place)
        } catch {
            throw Reason(error)
        }
    }

    private func source(_ commit: String) async throws(Reason) -> TribesPadSource {
        TribesPadSource(folder: try await releases.engine(commit))
    }

    public func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]? {
        artifact.engineCommit == commit ? NextBuild.parts(after: artifact) : nil
    }

    public func makesPipelines(_ artifact: ArtifactManifest) -> Bool { false }

    public func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart {
        throw EngineFailure(step: "pipelines", logTail: [], reason: .unsupported)
    }

    public func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data {
        try PartList(parts).engineData()
    }
}
