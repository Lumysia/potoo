import PotooInterface

nonisolated public protocol PlayerStacks: Sendable {
    var players: any Players { get }
    var photos: any PlayerPhotos { get }
    var games: any GamesStorage { get }
    func open(_ player: Player) async throws(Reason) -> OpenedPlayer
    /// The main device isn't told, so when another device keeps the list this one stays on it.
    func forget(_ player: PlayerID) async throws(Reason) -> Bool
    func eraseSaves(of player: Player) async throws(Reason)
    func erase(_ player: PlayerID) async throws(Reason)
}

nonisolated public struct OpenedPlayer: Sendable {
    public let services: AppServices
    public let close: @Sendable () async -> Void

    public init(services: AppServices, close: @escaping @Sendable () async -> Void) {
        self.services = services
        self.close = close
    }
}
