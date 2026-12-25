import PotooInterface

nonisolated public protocol PlayerStacks: Sendable {
    var players: any Players { get }
    var photos: any PlayerPhotos { get }
    var games: any GamesStorage { get }
    var owner: any OwnerCheck { get }
    func open(_ player: Player) async throws(Reason) -> OpenedPlayer
    /// Stops what runs whoever plays, so the games folder can move; the next `open` starts it again.
    func rest() async
    /// The main device isn't told, so when another device keeps the list this one stays on it.
    func forget(_ player: PlayerID) async throws(Reason) -> Bool
    func eraseSaves(of player: Player) async throws(Reason)
    func erase(_ player: PlayerID) async throws(Reason)
}

nonisolated public struct OpenedPlayer: Sendable {
    public let services: AppServices
    private let closing: @Sendable (_ keepingDownloads: Bool) async -> Void

    public init(services: AppServices, close: @escaping @Sendable (_ keepingDownloads: Bool) async -> Void) {
        self.services = services
        closing = close
    }

    /// Keeping its downloads lets the player's Burrow stay open until what they asked for is on
    /// this device; a player whose identity goes away can't.
    public func close(keepingDownloads: Bool) async {
        await closing(keepingDownloads)
    }
}
