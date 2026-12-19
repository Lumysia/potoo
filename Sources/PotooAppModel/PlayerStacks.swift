import PotooInterface

/// Opens the app for one player at a time. The device's parts stay open; the player's stores,
/// online identity and every service built on them open for that player and close again when
/// another one plays, so nothing of one player's runs while another's is open.
nonisolated public protocol PlayerStacks: Sendable {
    var players: any Players { get }
    /// The photos on this device, every player's.
    var photos: any PlayerPhotos { get }
    /// The folder installed games are kept in; it moves only while no player's part is open.
    var games: any GamesStorage { get }
    func open(_ player: Player) async throws(Reason) -> OpenedPlayer
    /// Removes what a player left on this device. Their identity, if any, is forgotten first.
    func erase(_ player: PlayerID) async throws(Reason)
}

/// One player's open app: the services the pages use, and how to close them all.
nonisolated public struct OpenedPlayer: Sendable {
    public let services: AppServices
    public let close: @Sendable () async -> Void

    public init(services: AppServices, close: @escaping @Sendable () async -> Void) {
        self.services = services
        self.close = close
    }
}
