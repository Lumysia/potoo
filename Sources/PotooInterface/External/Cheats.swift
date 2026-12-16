import Foundation

/// One cheat of a game's build, as the player turns it on and off.
public struct Cheat: Hashable, Sendable, Identifiable {
    /// Unique within the build's list; two cheats may share a name.
    public var id: String
    public var name: String
    public var isOn: Bool

    public init(id: String, name: String, isOn: Bool) {
        self.id = id
        self.name = name
        self.isOn = isOn
    }
}

/// The cheats known for one build of a game.
public struct CheatList: Hashable, Sendable {
    public var cheats: [Cheat]
    /// When the game's cheats were last looked up at their source; nil when never.
    public var checked: Date?

    public init(cheats: [Cheat] = [], checked: Date? = nil) {
        self.cheats = cheats
        self.checked = checked
    }
}

/// Cheats for the engine's games: looked up at a public source by each device, kept as a stamped
/// copy, and laid over the game at launch. The copy and the player's choices are in shared files,
/// so every device of the person has the same.
public protocol CheatLibrary: LaunchOverlays {
    /// The stored cheats of a build with the player's choices; never asks the source.
    func cheats(of title: TitleID, build: GameBuildID) async -> CheatList
    /// Looks the game's cheats up at their source and stores them. Unless `anew`, a copy looked up
    /// within the last day stands. `offline` when the source can't be reached.
    func fetch(_ title: TitleID, anew: Bool) async throws(Reason)
    /// Turns one cheat on or off; a running game follows within a moment.
    func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason)
}
