import Foundation
import Observation
import PotooInterface

/// A game's cheats page: the stored list at once, then one look at the sources when the copies
/// are older than a day.
@Observable
public final class CheatsModel {
    /// A version of the game as the page names it: the name its host gives it when the host has
    /// that version, its number when a collection gives one, and otherwise only its build.
    public struct VersionName: Hashable, Sendable {
        public var number: Int64?
        public var display: String?
        public var build: GameBuildID?

        public init(number: Int64? = nil, display: String? = nil, build: GameBuildID? = nil) {
            self.number = number
            self.display = display
            self.build = build
        }
    }

    public let title: TitleID
    /// Nil until the installed build's stored list is read.
    public private(set) var list: CheatList?
    /// The installed version, while the host it was chosen from is known.
    public private(set) var installedVersion: VersionName?
    /// The game's other versions the collections have cheats for, newest first.
    public private(set) var otherVersions: [VersionName] = []
    public private(set) var isFetching = false
    public var failure: Reason?

    private let library: any CheatLibrary
    private let services: AppServices

    public init(title: TitleID, library: any CheatLibrary, services: AppServices) {
        self.title = title
        self.library = library
        self.services = services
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
        if problem == nil { await services.sessions.cheatsChanged(of: title) }
        await reload()
        return problem
    }

    /// Deletes a cheat of the player's own.
    public func delete(_ cheat: Cheat) async {
        guard let build = await build() else { return }
        failure = await attempt { try await self.library.remove(cheat.id, of: self.title, build: build) }
        if failure == nil { await services.sessions.cheatsChanged(of: title) }
        await reload()
    }

    private func fetch(anew: Bool) async {
        isFetching = true
        let problem = await attempt { try await self.library.fetch(self.title, anew: anew) }
        isFetching = false
        await services.sessions.cheatsChanged(of: title)
        await reload()
        if anew || list?.checked == nil { failure = problem }
    }

    private func reload() async {
        guard let build = await build() else {
            list = CheatList()
            installedVersion = nil
            otherVersions = []
            return
        }
        let list: CheatList
        do throws(Reason) {
            list = try await library.cheats(of: title, build: build)
        } catch {
            failure = error
            self.list = self.list ?? CheatList()
            return
        }
        let choice = await services.library.choice(for: title)
        let offer = if let choice { await services.offer(of: choice, title: title) } else { HostGame?.none }
        let shown = Dictionary((offer?.versions ?? []).compactMap { version in version.display.map { (version.number, $0) } }) { first, _ in first }
        installedVersion = offer?.versions.first { $0.update == choice?.update }.map { VersionName(number: $0.number, display: $0.display) }
        otherVersions = list.otherBuilds.map { other in
            VersionName(number: other.version, display: other.version.flatMap { shown[$0] }, build: other.build)
        }
        self.list = list
    }

    private func build() async -> GameBuildID? {
        await services.installer.state(of: title).current?.artifact.gameBuild
    }
}
