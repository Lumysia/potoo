import PotooInterface

/// What one game takes on this device, by part, and what the player can free of it.
public struct GameStorage: Hashable, Sendable {
    /// The installed build without the previous version kept beside it.
    public var game: Int64
    /// The previous build kept for rollback, with what dropping it frees.
    public var previousVersion: Reclaimable?
    /// What the engine cached for the game outside its install, with what clearing it frees.
    public var caches: Reclaimable?

    public init(offers: [Reclaimable]) {
        previousVersion = offers.first { $0.kind == .fallback }
        caches = offers.first { $0.kind == .cache }
        game = max(0, (offers.first { $0.kind == .installed }?.bytes ?? 0) - (previousVersion?.bytes ?? 0))
    }

    public var total: Int64 {
        game + (previousVersion?.bytes ?? 0) + (caches?.bytes ?? 0)
    }

    public var isEmpty: Bool { total == 0 && previousVersion == nil && caches == nil }
}
