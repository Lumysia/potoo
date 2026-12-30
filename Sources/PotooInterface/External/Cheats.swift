import Foundation

/// One cheat of a game's build, as the player turns it on and off.
public struct Cheat: Hashable, Sendable, Identifiable {
    /// Unique within the build's list; two cheats may share a name.
    public var id: String
    public var name: String
    /// The section of the cheat file it lies in; nil outside any.
    public var section: String?
    public var isOn: Bool
    /// The player wrote or changed it; the source's cheats are never theirs to delete.
    public var isOwn: Bool
    /// Its code as the player edits it, one instruction per line.
    public var code: String

    public init(id: String, name: String, section: String? = nil, isOn: Bool, isOwn: Bool = false, code: String = "") {
        self.id = id
        self.name = name
        self.section = section
        self.isOn = isOn
        self.isOwn = isOwn
        self.code = code
    }
}

extension Array where Element == Cheat {
    /// Cheats as every list and menu of them shows them: in the file's order, a long list by the file's sections.
    public var folded: [FoldedRow<Cheat>] {
        Folding.list(self, section: \.section, name: \.name)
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

/// A public cheat collection, named and linked wherever its cheats are shown.
public struct CheatSource: Hashable, Sendable {
    public var name: String
    /// The collection's own page, where its authors are credited.
    public var page: URL

    public init(name: String, page: URL) {
        self.name = name
        self.page = page
    }
}

/// Another build of a game that the collections have cheats for. Cheats are bound to the
/// addresses of the build they were made for, so these never apply to any other build.
public struct CheatBuild: Hashable, Sendable {
    public var build: GameBuildID
    /// The game's version number of that build (`720896`), when a collection names it.
    public var version: Int64?

    public init(build: GameBuildID, version: Int64? = nil) {
        self.build = build
        self.version = version
    }
}

/// The cheats known for one build of a game.
public struct CheatList: Hashable, Sendable {
    public var cheats: [Cheat]
    /// When the game's cheats were last looked up at every source; nil until each was looked up once.
    public var checked: Date?
    /// The collections this build's cheats come from, in the order their cheats are listed.
    public var sources: [CheatSource]
    /// The game's other builds that the collections have cheats for, newest version first.
    public var otherBuilds: [CheatBuild]
    /// Whether there are collections to look the game up at; without any, its cheats are the player's own.
    public var hasCollections: Bool
    /// An instruction as the game's cheat sites write them, for whoever types one.
    public var codeExample: String

    public init(cheats: [Cheat] = [], checked: Date? = nil, sources: [CheatSource] = [], otherBuilds: [CheatBuild] = [], hasCollections: Bool = true, codeExample: String = "") {
        self.cheats = cheats
        self.checked = checked
        self.sources = sources
        self.otherBuilds = otherBuilds
        self.hasCollections = hasCollections
        self.codeExample = codeExample
    }
}

/// Cheats for the engine's games: looked up at several public collections by each device, each
/// kept as a stamped copy, merged per build, joined with the cheats the player wrote, and laid
/// over the game at launch. The copies, the player's own cheats and their choices are in shared
/// files, so every device of the person has the same.
public protocol CheatLibrary: LaunchOverlays {
    /// The stored cheats of a build with the player's choices; never asks the sources.
    func cheats(of title: TitleID, build: GameBuildID) async throws(Reason) -> CheatList
    /// Looks the game's cheats up at every collection and stores them. Unless `anew`, a copy looked
    /// up within the last day stands. A collection that can't be reached keeps its last copy while
    /// the others are still updated, and then `offline` is thrown.
    func fetch(_ title: TitleID, anew: Bool) async throws(Reason)
    /// Turns one cheat on or off; a running game follows within a moment.
    func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason)
    /// Keeps a cheat of the player's own for a build: a new one, or in place of `replacing`. A
    /// source's cheat saved under its own name is shown as the player's version from then on, and
    /// looking the source up again never changes it. `cheatNameInvalid`, `cheatNameTaken` when
    /// another cheat of the build has the name, `cheatCodeInvalid` with the `line` that isn't code and an `example` of one that is.
    func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason)
    /// Deletes a cheat of the player's own; the source's cheat it stood for is back.
    func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason)
}

/// The cheats of every platform's games, each kept by its platform's own library.
public struct PlatformCheats: CheatLibrary {
    private let libraries: ByPlatform<any CheatLibrary>

    public init(_ libraries: ByPlatform<any CheatLibrary>) {
        self.libraries = libraries
    }

    public func cheats(of title: TitleID, build: GameBuildID) async throws(Reason) -> CheatList {
        try await libraries[title]?.cheats(of: title, build: build) ?? CheatList(hasCollections: false)
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {
        try await libraries[title]?.fetch(title, anew: anew)
    }

    public func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        try await library(of: title).turn(cheat, on: on, of: title, build: build)
    }

    public func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason) {
        try await library(of: title).save(draft, replacing: replacing, of: title, build: build)
    }

    public func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason) {
        try await library(of: title).remove(cheat, of: title, build: build)
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        try await libraries[title]?.overlays(for: title, build: build) ?? []
    }

    private func library(of title: TitleID) throws(Reason) -> any CheatLibrary {
        guard let library = libraries[title] else { throw Reason.unsupported.with(["cheats": title.rawValue]) }
        return library
    }
}
