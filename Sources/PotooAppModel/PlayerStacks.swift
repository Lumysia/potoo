import BurrowCore
import PotooInterface

nonisolated public protocol PlayerStacks: Sendable {
    var players: any Players { get }
    var photos: any PlayerPhotos { get }
    var games: any GamesStorage { get }
    var owner: any OwnerCheck { get }
    var data: any DeviceData { get }
    /// This Mac's build host while no player's part is open, nil on other devices.
    var thisMac: (any ThisMacHost)? { get }
    func open(_ player: Player) async throws(Reason) -> OpenedPlayer
    /// Starts an online identity for a player who isn't added yet, beside the open one. Nothing of
    /// it stays unless the player is added: `forget` and `erase` undo it, and so does the next
    /// launch if the app ended before either.
    func setUp(_ player: PlayerID) async throws(Reason) -> any Setup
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
