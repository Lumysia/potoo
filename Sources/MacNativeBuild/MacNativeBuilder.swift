import EngineTools
import Foundation
import PotooBuildHost
import PotooConsole
import PotooInterface
import PotooMacNative
import PotooNxnative
import Synchronization

public struct MacNativeBuilder: EngineBuilder {
    public static let id: EngineID = .macNative
    public let packageFormats = Set<PackageFormat>([.nsp, .xci])
    public let isUnmodified = true

    public let traits = EngineTraits(
        engine: id,
        name: "MacNativeGames",
        targets: [EngineTarget(device: .mac, minimumOS: OSVersion(26))],
        buildsOn: [.macOS]
    )

    let config: MacNativeConfig
    private let checkouts: EngineCheckouts
    private let known: KnownPorts
    private let xcodes: Xcodes

    public init(config: MacNativeConfig, root: URL, xcodes: Xcodes = Xcodes()) {
        self.config = config
        self.xcodes = xcodes
        let folder = root.appending(path: "macnative", directoryHint: .isDirectory)
        checkouts = EngineCheckouts(repository: config.repository, folder: folder.appending(path: "engines"), holds: "tools/builder_jobs", environment: ToolEnvironment(path: config.path), source: config.source)
        known = KnownPorts(folder: folder.appending(path: "ports"))
    }

    public func isGame(_ application: URL) -> Bool {
        let plist = (try? Data(contentsOf: application.appending(path: "Contents/Info.plist"))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        return (plist?["CFBundleIdentifier"] as? String)?.hasPrefix("org.macnativegames.") ?? false
    }

    public func devices(for title: TitleID, version: Int64, at commit: String) -> [DeviceClass] {
        known.ports(at: commit)?[title.rawValue]?.builds(version) == true ? [.mac] : []
    }

    public func isReady(_ commit: String) -> Bool {
        checkouts.existing(commit) != nil && known.ports(at: commit) != nil
    }

    public func prepare(_ commit: String) async throws(Reason) {
        guard !isReady(commit) else { return }
        try known.keep(try await facts(at: commit).ports(), at: commit)
    }

    public func remove(_ commit: String) async throws(Reason) {
        try await checkouts.remove(commit)
        try known.forget(commit)
    }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        try await XcodeFacts.toolchain(of: xcode(at: manifest.engineCommit), sdk: "macosx", path: config.path)
    }

    public func compiler(at commit: String) async throws(Reason) -> Compiler? {
        try await xcode(at: commit).compiler
    }

    private func xcode(at commit: String) async throws(Reason) -> Xcode {
        let facts = try await facts(at: commit)
        return try await xcodes.pick(for: commit) { xcode async throws(Reason) in
            var facts = facts
            facts.developer = xcode.developer
            return try await facts.verdict()
        }
    }

    public func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?] {
        let contents = try await facts(at: commit).contents(of: files.map(\.url), control: control)
        return contents.enumerated().map { index, content in
            content.map {
                var found = SourceDescription(title: TitleID($0.title), kind: $0.kind, version: $0.version ?? 0)
                ControlFolder(control.appending(path: "\(index)", directoryHint: .isDirectory)).describe(&found)
                return found
            }
        }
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
        try NxnativeArtifact(entries: parts.map {
            NxnativeArtifact.Entry(path: $0.part.path, chunk: $0.chunk.digest, form: $0.part.isArchive ? .archive : .file)
        }).engineData()
    }

    func facts(at commit: String, with developer: String? = nil) async throws(Reason) -> PortFacts {
        try config.prepareHome()
        return PortFacts(config: config, checkout: try await checkouts.checkout(commit), python: config.python(at: commit), developer: developer)
    }
}

final class KnownPorts: Sendable {
    private let folder: URL
    private let read = Mutex<[String: [String: PortFacts.Port]]>([:])

    init(folder: URL) {
        self.folder = folder
    }

    func ports(at commit: String) -> [String: PortFacts.Port]? {
        read.withLock { read in
            if let known = read[commit] { return known }
            read[commit] = try? file(commit).read()
            return read[commit]
        }
    }

    func keep(_ ports: [String: PortFacts.Port], at commit: String) throws(Reason) {
        try file(commit).write(ports)
        read.withLock { $0[commit] = ports }
    }

    func forget(_ commit: String) throws(Reason) {
        read.withLock { $0[commit] = nil }
        try FileCloner.remove(file(commit).url)
    }

    private func file(_ commit: String) -> StoredFile<[String: PortFacts.Port]> {
        StoredFile(folder.appending(path: "\(commit).json"))
    }
}
