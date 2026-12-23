import PotooInterface

/// A file the build host on this Mac holds too is also counted in `shared`, since removing the game
/// here doesn't free it.
public struct GameStorage: Hashable, Sendable {
    public var game: Int64
    public var previousVersion: Reclaimable?
    public var caches: Reclaimable?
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
