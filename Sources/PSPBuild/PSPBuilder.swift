import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooParts
import PotooPSP

/// Puts a PSP game beside the engine that plays it. Nothing is compiled: the engine comes finished
/// from its release, and the game stays the file it is.
public struct PSPBuilder: EngineBuilder {
    public static let id: EngineID = .ppsspp
    public let packageFormats = Set<PackageFormat>([.pspDisc, .pspPackage, .pspUpdate])

    public let traits = EngineTraits(
        engine: id,
        name: "PPSSPP",
        targets: [
            EngineTarget(device: .iPhone, minimumOS: OSVersion(26)),
            EngineTarget(device: .iPad, minimumOS: OSVersion(26)),
            EngineTarget(device: .mac, minimumOS: OSVersion(26)),
        ],
        delivery: .sharedApp,
        buildsOn: [.macOS]
    )

    /// Raised when the parts made of the same release and game change, so a finished build isn't
    /// handed out in the old form.
    private static let packing = "1"

    private let releases: ReleasedEngines

    public init(config: PSPConfig, root: URL) {
        releases = ReleasedEngines(config.releases, in: root.appending(path: "ppsspp/engines"), named: "engine", environment: PSPConfig.environment, unpack: PSPRelease.unpacking)
    }

    public func isGame(_ application: URL) -> Bool { false }

    public func isReady(_ commit: String) -> Bool { releases.existing(commit) != nil }

    public func prepare(_ commit: String) async throws(Reason) { _ = try await releases.engine(commit) }

    public func remove(_ commit: String) async throws(Reason) { try await releases.remove(commit) }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain { Toolchain(["packing": Self.packing]) }

    public func compiler(at commit: String) async throws(Reason) -> Compiler? { nil }

    /// A build is one game file with what was made for it.
    public func combines(_ packages: [PackageFormat], layered: Bool, at commit: String) -> Bool { packages.count { $0 != .pspUpdate } == 1 }

    public func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?] {
        let reader = try await release(commit).reader
        var found: [SourceDescription?] = []
        for (index, file) in files.enumerated() {
            let art = control.appending(path: "\(index)", directoryHint: .isDirectory)
            found.append(try await PSPFile.read(file.url, with: reader, art: art).description(art: art))
        }
        return found
    }

    public func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        try await GamePlatform.psp.art(kind, of: title, to: file)
    }

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let step = "packing", start = ContinuousClock.now
        events(.stepStarted(name: step, index: 0, count: 1))
        do throws(Reason) {
            let output = try await pack(job)
            events(.stepEnded(StepOutcome(name: step, ok: true, summary: "", elapsed: ContinuousClock.now - start)))
            return output
        } catch {
            throw EngineFailure(step: step, logTail: [], reason: error)
        }
    }

    private func pack(_ job: EngineJob) async throws(Reason) -> EngineOutput {
        let manifest = job.manifest
        guard job.codeMods.isEmpty else { throw Reason.unsupported.with(["mods": "code"]) }
        if let setting = manifest.options.keys.sorted().first { throw Reason.unsupported.with(["setting": setting.rawValue]) }
        let release = try await release(manifest.engineCommit)
        try FileManager.default.createDirectory(at: job.outputFolder, withIntermediateDirectories: true, reason: "output")
        let packages = try await PSPPackages(of: job, with: release.reader)
        guard let build = packages.game.gameBuild(of: manifest.base, updatedBy: packages.update?.about) else { throw Reason.malformed.with(["source": manifest.base.rawValue]) }
        let (engine, place) = manifest.target.platform == .macOS ? (release.app, PSPGame.app) : (release.framework, PSPGame.framework)
        var parts = [
            try archive(engine, as: place, .code, in: job.outputFolder.appending(path: "engine.tar")),
            try archive(release.assets, as: PSPGame.assets, .code, in: job.outputFolder.appending(path: "assets.tar")),
            EnginePart(role: .gameData, file: packages.file, path: PSPGame.file(ending: packages.file.pathExtension.lowercased())),
        ]
        for (index, extra) in ([packages.update].compactMap { $0 } + packages.addons).enumerated() {
            let folder = job.workFolder.appending(path: "extra-\(index)", directoryHint: .isDirectory)
            _ = try await Tool.output(release.reader.path, ["--unpack", extra.file.path, folder.path], environment: PSPConfig.environment)
            parts.append(try archive(folder, as: extra.place, .gameData, in: job.outputFolder.appending(path: "extra-\(index).tar")))
            try? FileManager.default.removeItem(at: folder)
        }
        return EngineOutput(gameBuild: build, parts: parts)
    }

    private func archive(_ folder: URL, as path: String, _ role: ChunkRole, in file: URL) throws(Reason) -> EnginePart {
        guard FileManager.default.fileExists(atPath: folder.path) else { throw Reason.unsupported.with(["missing": path]) }
        try FolderArchive.write(folder, to: file)
        return EnginePart(role: role, file: file, path: path, isArchive: true)
    }

    private func release(_ commit: String) async throws(Reason) -> PSPRelease {
        PSPRelease(folder: try await releases.engine(commit))
    }

    public func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]? {
        NextBuild.parts(after: artifact, remade: artifact.engineCommit == commit ? [] : [.code])
    }

    public func makesPipelines(_ artifact: ArtifactManifest) -> Bool { false }

    public func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart {
        throw EngineFailure(step: "pipelines", logTail: [], reason: .unsupported)
    }

    public func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data {
        try PartList(parts).engineData()
    }
}
