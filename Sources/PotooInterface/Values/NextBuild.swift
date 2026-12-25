import Foundation

/// What the next build of a game at the engine a host offers will be made of, as far as the host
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

    public var platform: Platform
    /// The game files it is made from: base, update and DLC.
    public var sources: Set<Digest>
    public var parts: [Part]

    public init(platform: Platform, sources: Set<Digest>, parts: [Part]) {
        self.platform = platform
        self.sources = sources
        self.parts = parts
    }

    /// The next build after `artifact`, when the engine makes the parts in `remade` again.
    public init(after artifact: ArtifactManifest, platform: Platform, sources: Set<Digest>, remade: Set<ChunkRole> = []) {
        self.init(platform: platform, sources: sources, parts: artifact.chunks.map { Part(chunk: $0, isRemade: remade.contains($0.role)) })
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

    /// Nil when the host can't tell.
    public var estimate: Estimate?

    public init(estimate: Estimate? = nil) {
        self.estimate = estimate
    }
}

extension NextBuild {
    /// The parts `device` downloads: those every device shares and those made for its GPU.
    public func parts(for device: DeviceInfo) -> [Part] {
        parts.filter { $0.chunk.variant == nil || $0.chunk.variant == device.gpuArchitecture }
    }
}

extension GameUpdate.Estimate {
    /// What going from `installed` to `next` costs `device`.
    public init(from installed: ArtifactManifest, to next: NextBuild, on device: DeviceInfo) {
        let held = Set(installed.chunks.map(\.digest))
        let parts = next.parts(for: device)
        self.init(
            download: parts.filter { $0.isRemade || !held.contains($0.chunk.digest) }.reduce(0) { $0 + $1.chunk.size },
            remakesShaders: parts.contains { $0.isRemade && $0.chunk.role == .shaderLibrary }
        )
    }
}

extension HostGame {
    /// The build the host makes next of `choice` for `platform`; nil when it hasn't made one
    /// of those game files for that platform yet.
    public func next(of choice: PlayChoice, for platform: Platform) -> NextBuild? {
        guard choice.title == title, choice.base == base else { return nil }
        let sources = Set([choice.base] + choice.dlc + [choice.update].compactMap(\.self))
        return next?.first { $0.platform == platform && $0.sources == sources }
    }

    /// Roughly how many bytes `device` downloads to install `choice` when it has none of the
    /// game yet; nil when the host can't tell.
    public func download(of choice: PlayChoice, on device: DeviceInfo) -> Int64? {
        next(of: choice, for: device.deviceClass.platform).map { $0.parts(for: device).reduce(0) { $0 + $1.chunk.size } }
    }
}

extension HostCatalog {
    /// The update this host offers a device that has `installed` of the game `choice` plays; nil
    /// when that build is already made with the engine the host offers.
    public func update(of installed: ArtifactManifest, choice: PlayChoice, on device: DeviceInfo) -> GameUpdate? {
        guard installed.engineCommit != engineCommit else { return nil }
        let next = games.first { $0.title == installed.title && $0.base == choice.base }?.next(of: choice, for: device.deviceClass.platform)
        return GameUpdate(estimate: next.map { GameUpdate.Estimate(from: installed, to: $0, on: device) })
    }
}
