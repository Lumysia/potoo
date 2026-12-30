import EngineTools
import Foundation
import PotooBuildHost
import PotooConsole
import PotooInterface
import PotooS2Arm
import PotooNxnative
import PotooParts
import Synchronization

public struct S2ArmBuilder: EngineBuilder {
    public static let id: EngineID = .s2arm
    public let isUnmodified = true
    public let needsConsoleKeys = true
    public let packageFormats = Set<PackageFormat>([.nsp, .xci])

    public let traits = EngineTraits(
        engine: id,
        name: "S2Arm",
        targets: [EngineTarget(device: .mac, minimumOS: OSVersion(15))],
        buildsOn: [.macOS]
    )

    let config: S2ArmConfig
    private let releases: ReleasedEngines
    private let unsupported: UnsupportedGames
    private let xcodes: Xcodes

    public init(config: S2ArmConfig, root: URL) {
        self.init(config: config, root: root, unpack: S2ArmImage.unpacking)
    }

    init(config: S2ArmConfig, root: URL, xcodes: Xcodes = Xcodes(), unpack: @escaping ReleasedEngines.Unpack) {
        self.config = config
        self.xcodes = xcodes
        let folder = root.appending(path: "s2arm", directoryHint: .isDirectory)
        releases = ReleasedEngines(config.releases, in: folder.appending(path: "engines"), named: "S2Arm.app", environment: S2ArmConfig.environment, unpack: unpack)
        unsupported = UnsupportedGames(file: folder.appending(path: "unsupported.json"))
    }

    public func isGame(_ application: URL) -> Bool {
        let plist = (try? Data(contentsOf: application.appending(path: "Contents/Info.plist"))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        return (plist?["CFBundleIdentifier"] as? String)?.hasPrefix("org.s2arm.macos.host") ?? false
    }

    public func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass] {
        unsupported.contains(title, version: version) ? [] : [.mac]
    }

    public func isReady(_ commit: String) -> Bool {
        releases.existing(commit) != nil
    }

    public func prepare(_ commit: String) async throws(Reason) {
        _ = try await releases.engine(commit)
    }

    func app(_ commit: String) async throws(Reason) -> S2ArmApp {
        S2ArmApp(url: try await releases.engine(commit))
    }

    public func remove(_ commit: String) async throws(Reason) {
        try await releases.remove(commit)
    }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        var toolchain = try await XcodeFacts.toolchain(of: xcode(at: manifest.engineCommit), sdk: "macosx", path: S2ArmConfig.environment.path)
        toolchain.components["packing"] = MadeGame.packing
        return toolchain
    }

    public func compiler(at commit: String) async throws(Reason) -> Compiler? {
        try await xcode(at: commit).compiler
    }

    private func xcode(at commit: String) async throws(Reason) -> Xcode {
        try await xcodes.pick(for: commit) { _ in XcodeVerdict(fits: true) }
    }

    public func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?] {
        let reader = PackageReader(app: try await app(commit), keys: config.keys)
        var found: [SourceDescription?] = []
        for (index, file) in files.enumerated() {
            let package = try await reader.read(file.url, icons: control.appending(path: "\(index)", directoryHint: .isDirectory))
            if let package, !package.runs { try unsupported.add(package.game, version: package.version) }
            found.append(package?.description)
        }
        return found
    }

    public func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        try await GamePlatform.nintendoSwitch.art(kind, of: title, to: file)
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

final class UnsupportedGames: Sendable {
    private let file: StoredFile<[String: Set<Int64>]>
    private let known: Mutex<[String: Set<Int64>]>

    init(file: URL) {
        self.file = StoredFile(file)
        known = Mutex((try? self.file.read()) ?? [:])
    }

    func contains(_ title: TitleID, version: Int64) -> Bool {
        known.withLock { $0[title.rawValue]?.contains(version) ?? false }
    }

    func add(_ title: TitleID, version: Int64) throws(Reason) {
        let changed = known.withLock { known in
            known[title.rawValue, default: []].insert(version).inserted ? known : nil
        }
        if let changed { try file.write(changed) }
    }
}
