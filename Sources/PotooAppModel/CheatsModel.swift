import Foundation
import Observation
import PotooInterface

@Observable
public final class CheatsModel {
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
    public private(set) var list: CheatList?
    public private(set) var installedVersion: VersionName?
    public private(set) var otherVersions: [VersionName] = []
    public private(set) var isFetching = false
    public var searchText = ""
    public var failure: Reason?

    private let library: any CheatLibrary
    private let services: AppServices

    public init(title: TitleID, library: any CheatLibrary, services: AppServices) {
        self.title = title
        self.library = library
        self.services = services
    }

    public var turnedOn: [Cheat] {
        guard let cheats = list?.cheats, cheats.count > Folding.limit else { return [] }
        return cheats.filter(\.isOn)
    }

    public var isSearching: Bool { !SearchQuery(searchText).isEmpty }

    public var found: [Cheat] {
        let query = SearchQuery(searchText)
        return (list?.cheats ?? []).filter { query.matches($0.name, $0.section) }
    }

    public func load() async {
        await reload()
        await fetch(anew: false)
    }

    public func refresh() async {
        await fetch(anew: true)
    }

    public func turn(_ cheat: Cheat, on: Bool) async {
        guard let build = await build() else { return }
        failure = await attempt { try await self.library.turn(cheat.id, on: on, of: self.title, build: build) }
        await reload()
    }

    public func save(_ draft: CheatDraft, replacing: Cheat?) async -> Reason? {
        guard let build = await build() else { return .notInstalled }
        let problem = await attempt { try await self.library.save(draft, replacing: replacing?.id, of: self.title, build: build) }
        if problem == nil { await services.sessions.cheatsChanged(of: title) }
        await reload()
        return problem
    }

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
