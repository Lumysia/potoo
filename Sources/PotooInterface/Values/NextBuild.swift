import Foundation

/// What the next build of a game with the version of an engine a host builds with will be made of, as far as the host
/// knows before it runs: the parts of the build it starts from, each kept or made again. With it
/// a device can tell how big an update is before asking for one.
public struct NextBuild: Codable, Hashable, Sendable {
    public struct Part: Codable, Hashable, Sendable {
        /// The part as the host has it now; when it is made again its size is the estimate and
        /// its digest will change.
        public var chunk: Chunk
        public var isRemade: Bool

        public init(chunk: Chunk, isRemade: Bool) {
            self.chunk = chunk
            self.isRemade = isRemade
        }
    }

    public var engine: EngineID
    public var platform: Platform
    /// The game files it is made from: base, update and DLC.
    public var sources: Set<Digest>
    public var parts: [Part]

    public init(engine: EngineID, platform: Platform, sources: Set<Digest>, parts: [Part]) {
        self.engine = engine
        self.platform = platform
        self.sources = sources
        self.parts = parts
    }

    /// The next build after `artifact`, when the engine makes the parts in `remade` again.
    public init(after artifact: ArtifactManifest, platform: Platform, sources: Set<Digest>, remade: Set<ChunkRole> = []) {
        self.init(engine: artifact.engine, platform: platform, sources: sources, parts: Self.parts(after: artifact, remade: remade))
    }

    public static func parts(after artifact: ArtifactManifest, remade: Set<ChunkRole> = []) -> [Part] {
        artifact.chunks.map { Part(chunk: $0, isRemade: remade.contains($0.role)) }
    }
}

/// A newer build of an installed game that its host can make.
public struct GameUpdate: Hashable, Sendable {
    /// How big the update is, from the parts the device has and those the host will make again.
    public struct Estimate: Hashable, Sendable {
        /// Roughly how many bytes the device will download.
        public var download: Int64
        /// Whether the host makes the game's shaders again first, by far its longest step.
        public var remakesShaders: Bool

        public init(download: Int64, remakesShaders: Bool) {
            self.download = download
            self.remakesShaders = remakesShaders
        }
    }

    /// What the newer build has that the installed one doesn't, in the order to name them.
    public enum Change: Hashable, Sendable, CaseIterable {
        case gameVersion
        case addOns
        case codeMods
        case engine
    }

    /// Nil when the host can't tell.
    public var estimate: Estimate?
    public var changes: Set<Change>
    /// The version of the game it brings, when that changes and the host lists it.
    public var gameVersion: HostGame.Version?
    /// The engine and the version of it the newer build is made with, when that changes.
    public var engine: String?

    public init(estimate: Estimate? = nil, changes: Set<Change> = [], gameVersion: HostGame.Version? = nil, engine: String? = nil) {
        self.estimate = estimate
        self.changes = changes
        self.gameVersion = gameVersion
        self.engine = engine
    }
}

extension NextBuild {
    /// The parts `device` downloads: those every device shares and those made for its GPU.
    public func parts(for device: DeviceInfo) -> [Part] {
        parts.filter { $0.chunk.variant == nil || $0.chunk.variant == device.gpuArchitecture }
    }

    /// Roughly how many bytes `device` downloads when it already has the chunks in `held`.
    public func download(on device: DeviceInfo, holding held: Set<Digest>) -> Int64 {
        parts(for: device).filter { $0.isRemade || !held.contains($0.chunk.digest) }.reduce(0) { $0 + $1.chunk.size }
    }
}

extension GameUpdate.Estimate {
    /// What going from `installed` to `next` costs `device`.
    public init(from installed: ArtifactManifest, to next: NextBuild, on device: DeviceInfo) {
        let held = Set(installed.chunks.map(\.digest))
        self.init(
            download: next.download(on: device, holding: held),
            remakesShaders: next.parts(for: device).contains { $0.isRemade && $0.chunk.role == .shaderLibrary }
        )
    }
}

extension HostGame {
    /// The build the host makes next of `choice` with `engine` for `platform`; nil when it hasn't
    /// made one of those game files that way yet.
    public func next(of choice: PlayChoice, with engine: EngineID, for platform: Platform) -> NextBuild? {
        guard choice.title == title, choice.base == base else { return nil }
        let sources = Set([choice.base] + choice.dlc + [choice.update].compactMap(\.self))
        return next?.first { $0.engine == engine && $0.platform == platform && $0.sources == sources }
    }
}

extension HostCatalog {
    /// Roughly how many bytes `device` downloads to install `choice` when it has only the
    /// chunks in `held`; nil when the host can't tell.
    public func download(of choice: PlayChoice, on device: DeviceInfo, with runtimes: EngineRegistry, holding held: Set<Digest> = []) -> Int64? {
        guard let build = try? engine(for: choice, on: device, with: runtimes) else { return nil }
        return next(of: choice, with: build, for: device).map { $0.download(on: device, holding: held) }
    }

    /// The update a device that has `installed`, made from `made`, gets to play `choice`: a build
    /// with the engine or a newer compiler this host builds with now, or of other game files or code mods than `made`;
    /// `codeMods` gives the mods of a choice that go into a build with an engine. Nil when
    /// `installed` already is that build. The size is known only when the code mods stay and
    /// the host has looked ahead at that build.
    public func update(of installed: ArtifactManifest, madeFrom made: PlayChoice?, choice: PlayChoice, on device: DeviceInfo, with runtimes: EngineRegistry, codeMods: (PlayChoice, EngineID) -> [ModSelection]) -> GameUpdate? {
        let build = try? engine(for: choice, on: device, with: runtimes)
        let keepsCode = made.map { codeMods($0, installed.engine) == codeMods(choice, build?.engine ?? installed.engine) } ?? true
        let isRechosen = made.map { !choice.hasTheSameGameFiles(as: $0) } == true || !keepsCode
        var changes = made.map(choice.changes(from:)) ?? []
        if !keepsCode { changes.insert(.codeMods) }
        let version = changes.contains(.gameVersion) ? games.first { $0.title == choice.title }?.versions.first { $0.update == choice.update } : nil
        guard let build else { return isRechosen ? GameUpdate(changes: changes, gameVersion: version) : nil }
        let isNewEngine = build != installed.builtWith || engines.contains { $0.hasNewerCompiler(than: installed) }
        guard isRechosen || isNewEngine else { return nil }
        if isNewEngine { changes.insert(.engine) }
        return GameUpdate(
            estimate: keepsCode ? next(of: choice, with: build, for: device).map { GameUpdate.Estimate(from: installed, to: $0, on: device) } : nil,
            changes: changes,
            gameVersion: version,
            engine: isNewEngine ? engines.name(of: build) : nil
        )
    }

    /// A host looks ahead only for the version of each engine it builds with by itself.
    private func next(of choice: PlayChoice, with build: BuildEngine, for device: DeviceInfo) -> NextBuild? {
        guard engines.first(where: { $0.id == build.engine })?.current == build.commit else { return nil }
        return games.first { $0.title == choice.title }?.next(of: choice, with: build.engine, for: device.deviceClass.platform)
    }
}

extension PlayChoice {
    /// Whether a build made from `other` comes from the same host and game files.
    public func hasTheSameGameFiles(as other: PlayChoice) -> Bool {
        title == other.title && host == other.host && base == other.base && update == other.update && dlc == other.dlc
    }

    func changes(from other: PlayChoice) -> Set<GameUpdate.Change> {
        var changes: Set<GameUpdate.Change> = []
        if base != other.base || update != other.update { changes.insert(.gameVersion) }
        if dlc != other.dlc { changes.insert(.addOns) }
        return changes
    }
}
