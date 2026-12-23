import Foundation

/// The players on this device and which one is playing now. Device data: never synced. Each
/// player's own data lives in stores opened for that player alone; this module only keeps who
/// they are.
public protocol Players: Sendable {
    /// Every player, in the order they were added.
    func all() async throws(Reason) -> [Player]
    /// The player the app opens with: the one active last.
    func active() async throws(Reason) -> Player
    func add(name: String, avatar: PlayerAvatar) async throws(Reason) -> Player
    func edit(_ player: PlayerID, name: String, avatar: PlayerAvatar) async throws(Reason)
    /// Gives a player an online identity, or with nil makes it local again. An identity belongs
    /// to at most one player on a device.
    func setIdentity(_ person: PersonRef?, of player: PlayerID) async throws(Reason)
    /// Removes a player; the last one can't be removed. Removing the active player makes the
    /// first remaining one active.
    func remove(_ player: PlayerID) async throws(Reason)
    func activate(_ player: PlayerID) async throws(Reason)
    /// Whether the app asks who is playing each time it opens.
    func asksAtLaunch() async -> Bool
    func setAsksAtLaunch(_ asks: Bool) async throws(Reason)
    func changes() -> AsyncStream<PlayersChange>
}

public enum PlayersChange: Hashable, Sendable {
    case players
    case active(PlayerID)
}
