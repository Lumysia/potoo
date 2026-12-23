import PotooInterface

/// What taking every waiting update at once comes to.
public struct UpdateBatch: Hashable, Sendable {
    public var games: Int
    /// The games whose shaders are all made again.
    public var large: Int
    public var download: Int64
    /// Whether every update's size is known; otherwise `download` is the least it can be.
    public var isComplete: Bool

    /// Whether the player is asked first: only when it holds a large update.
    public var needsConfirmation: Bool { large > 0 }

    public init(_ updates: [GameUpdate]) {
        let estimates = updates.compactMap(\.estimate)
        games = updates.count
        large = estimates.count(where: \.remakesShaders)
        download = estimates.reduce(0) { $0 + $1.download }
        isComplete = estimates.count == updates.count
    }
}
