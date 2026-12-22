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
    /// Forgets the identity of a player whose part isn't open, without going online. Returns
    /// whether no device list names this device any more; the main device isn't told, so when
    /// another device keeps the list this one stays on it.
    func forget(_ player: PlayerID) async throws(Reason) -> Bool
    /// Deletes the saves that are the player's alone from this device, while they still have
    /// their slot and their part isn't open.
    func eraseSaves(of player: Player) async throws(Reason)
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
