import Foundation
import Observation
import PotooInterface

/// A game's cheats page: the stored list at once, then one look at the source when the copy is
/// older than a day.
@Observable
public final class CheatsModel {
    public let title: TitleID
    /// Nil until the installed build's stored list is read.
    public private(set) var list: CheatList?
    public private(set) var isFetching = false
    public var failure: Reason?

    private let library: any CheatLibrary
    private let installer: any Installer
    private let sessions: any PlaySessions

    public init(title: TitleID, library: any CheatLibrary, installer: any Installer, sessions: any PlaySessions) {
        self.title = title
        self.library = library
        self.installer = installer
        self.sessions = sessions
    }

    public func load() async {
        await reload()
        await fetch(anew: false)
    }

    /// Looks at the source again now, whatever the copy's age.
    public func refresh() async {
        await fetch(anew: true)
    }

    public func turn(_ cheat: Cheat, on: Bool) async {
        guard let build = await build() else { return }
        failure = await attempt { try await self.library.turn(cheat.id, on: on, of: self.title, build: build) }
        await reload()
    }

    /// Keeps a cheat the player typed, new or in place of `replacing`; returns what is wrong with
    /// it, for the editor to say beside the field.
    public func save(_ draft: CheatDraft, replacing: Cheat?) async -> Reason? {
        guard let build = await build() else { return .notInstalled }
        let problem = await attempt { try await self.library.save(draft, replacing: replacing?.id, of: self.title, build: build) }
        if problem == nil { await sessions.cheatsChanged(of: title) }
        await reload()
        return problem
    }

    /// Deletes a cheat of the player's own.
    public func delete(_ cheat: Cheat) async {
        guard let build = await build() else { return }
        failure = await attempt { try await self.library.remove(cheat.id, of: self.title, build: build) }
        if failure == nil { await sessions.cheatsChanged(of: title) }
        await reload()
    }

    private func fetch(anew: Bool) async {
        isFetching = true
        let problem = await attempt { try await self.library.fetch(self.title, anew: anew) }
        isFetching = false
        if problem == nil { await sessions.cheatsChanged(of: title) }
        await reload()
        if anew || list?.checked == nil { failure = problem }
    }

    private func reload() async {
        guard let build = await build() else {
            list = CheatList()
            return
        }
        list = await library.cheats(of: title, build: build)
    }

    private func build() async -> GameBuildID? {
        await installer.state(of: title).current?.artifact.gameBuild
    }
}
