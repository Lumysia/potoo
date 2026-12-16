import Foundation

/// One cheat of a game's build, as the player turns it on and off.
public struct Cheat: Hashable, Sendable, Identifiable {
    /// Unique within the build's list; two cheats may share a name.
    public var id: String
    public var name: String
    public var isOn: Bool
    /// The player wrote or changed it; the source's cheats are never theirs to delete.
    public var isOwn: Bool
    /// Its code as the player edits it, one instruction per line.
    public var code: String

    public init(id: String, name: String, isOn: Bool, isOwn: Bool = false, code: String = "") {
        self.id = id
        self.name = name
        self.isOn = isOn
        self.isOwn = isOwn
        self.code = code
    }
}

/// A cheat as the player types it.
public struct CheatDraft: Hashable, Sendable {
    public var name: String
    public var code: String

    public init(name: String = "", code: String = "") {
        self.name = name
        self.code = code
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
/// copy, joined with the cheats the player wrote, and laid over the game at launch. The copy, the
/// player's own cheats and their choices are in shared files, so every device of the person has
/// the same.
public protocol CheatLibrary: LaunchOverlays {
    /// The stored cheats of a build with the player's choices; never asks the source.
    func cheats(of title: TitleID, build: GameBuildID) async -> CheatList
    /// Looks the game's cheats up at their source and stores them. Unless `anew`, a copy looked up
    /// within the last day stands. `offline` when the source can't be reached.
    func fetch(_ title: TitleID, anew: Bool) async throws(Reason)
    /// Turns one cheat on or off; a running game follows within a moment.
    func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason)
    /// Keeps a cheat of the player's own for a build: a new one, or in place of `replacing`. A
    /// source's cheat saved under its own name is shown as the player's version from then on, and
    /// looking the source up again never changes it. `cheatNameInvalid`, `cheatNameTaken` when
    /// another cheat of the build has the name, `cheatCodeInvalid` with the `line` that isn't code.
    func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason)
    /// Deletes a cheat of the player's own; the source's cheat it stood for is back.
    func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason)
}
