import Foundation

/// What Potoo keeps on this device apart from its build host, in bytes, for the question asked
/// before removing it.
public struct DeviceContents: Hashable, Sendable {
    /// The installed games; nil while their drive isn't connected.
    public var games: Int64?
    /// Players, saves, settings, mods, chats and everything else.
    public var others: Int64
    /// The drive the games are on, or empty for the start-up disk.
    public var gamesVolume: String

    public init(games: Int64? = 0, others: Int64 = 0, gamesVolume: String = "") {
        self.games = games
        self.others = others
        self.gamesVolume = gamesVolume
    }
}

/// Everything Potoo keeps on this device, and taking it away. Screenshots, exported files and
/// what is in iCloud are the person's own and stay.
public protocol DeviceData: Sendable {
    func contents() async -> DeviceContents
    /// Deletes it all. Runs only when no player's part is open. Once it has begun, a Potoo opened
    /// later starts as new, and finishes deleting what an interruption left.
    func erase() async throws(Reason)
    /// Clears what the system itself keeps for the app, and ends the app.
    func quit() async
}
