import PotooInterface

nonisolated public protocol PlayerStacks: Sendable {
    var players: any Players { get }
    var photos: any PlayerPhotos { get }
    var games: any GamesStorage { get }
    var owner: any OwnerCheck { get }
    func open(_ player: Player) async throws(Reason) -> OpenedPlayer
    func rest() async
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

    public func close(keepingDownloads: Bool) async {
        await closing(keepingDownloads)
    }
}
