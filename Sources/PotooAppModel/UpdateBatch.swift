import PotooInterface

nonisolated public struct UpdateBatch: Hashable, Sendable {
    public var games: Int
    public var large: Int
    public var download: Int64
    public var isComplete: Bool

    public var needsConfirmation: Bool { large > 0 }

    public init(_ updates: [GameUpdate]) {
        let estimates = updates.compactMap(\.estimate)
        games = updates.count
        large = estimates.count(where: \.remakesShaders)
        download = estimates.reduce(0) { $0 + $1.download }
        isComplete = estimates.count == updates.count
    }
}
