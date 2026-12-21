import PotooInterface

/// What one game takes on this device, by part, and what the player can free of it. Every size
/// is what the files take on the disk, each file once: a file the build host on this Mac holds
/// too is part of the game and is also counted in `shared`, since removing the game here doesn't
/// free it.
public struct GameStorage: Hashable, Sendable {
    /// The installed build without the previous version kept beside it.
    public var game: Int64
    /// The previous build kept for rollback; `bytes` is what dropping it frees, `size` what it takes.
    public var previousVersion: Reclaimable?
    /// What the engine cached for the game outside its install, with what clearing it frees.
    public var caches: Reclaimable?
    /// The part of the game and its previous version that the build host on this Mac holds too.
    public var shared: Int64

    public init(offers: [Reclaimable]) {
        let installed = offers.first { $0.kind == .installed }
        previousVersion = offers.first { $0.kind == .fallback }
        caches = offers.first { $0.kind == .cache }
        game = max(0, (installed?.size ?? 0) - (previousVersion?.size ?? 0))
        shared = installed?.shared ?? 0
    }

    public var total: Int64 {
        game + (previousVersion?.size ?? 0) + (caches?.size ?? 0)
    }

    public var isEmpty: Bool { total == 0 && previousVersion == nil && caches == nil }
}
