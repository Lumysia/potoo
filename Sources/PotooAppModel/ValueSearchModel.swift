import Foundation
import Observation
import PotooInterface

/// Find a Value: the player types a number they see in the running game, plays until it
/// changes, and narrows the places that hold it down to the one that is it; then sets it, keeps
/// it there, or saves it as a cheat. The search itself lives with the game, so the page shows
/// the same search when it is opened again.
@Observable
public final class ValueSearchModel {
    public let title: TitleID
    public var kind: ValueKind = .whole32
    public var comparison: ValueComparison = .equal
    public var text = ""
    /// Nil while there is no search.
    public private(set) var state: ValueSearchState?
    /// The first places of the search, once few enough are left to tell apart.
    public private(set) var places: [FoundPlace] = []
    public private(set) var held: [HeldPlace] = []
    public private(set) var isSearching = false
    public private(set) var isLoaded = false
    public var failure: Reason?

    /// Places are listed once no more than this many are left; more than that can't be told apart by eye.
    public static let listed = 50

    private let search: any ValueSearch
    private let services: AppServices

    public init(title: TitleID, search: any ValueSearch, services: AppServices) {
        self.title = title
        self.search = search
        self.services = services
    }

    /// The comparisons that make sense now: a new search, and one that matched too many places
    /// to keep, compare with a typed value only.
    public var comparisons: [ValueComparison] {
        guard let state, !state.hasTooMany else { return ValueComparison.opening }
        return ValueComparison.allCases
    }

    public var canSearch: Bool {
        !isSearching && (!comparison.takesValue || !text.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    public var savesCheats: Bool { services.cheats != nil }

    public func load() async {
        failure = await attempt {
            self.state = try await self.search.state()
            try await self.list()
        }
        if let state { kind = state.kind }
        settleComparison()
        isLoaded = true
    }

    /// Searches everywhere when there is no search yet, and narrows the search otherwise.
    public func go() async {
        isSearching = true
        defer { isSearching = false }
        failure = await attempt {
            self.state = if self.state == nil {
                try await self.search.search(self.kind, self.comparison, value: self.text)
            } else {
                try await self.search.narrow(self.comparison, value: self.text)
            }
            try await self.list()
        }
        settleComparison()
    }

    public func startOver() async {
        failure = await attempt {
            try await self.search.reset()
            self.state = nil
            self.places = []
        }
        settleComparison()
    }

    /// Reads the listed places' values again, as the game has them now.
    public func refresh() async {
        failure = await attempt { try await self.list() }
    }

    public func write(_ value: String, to place: FoundPlace) async -> Reason? {
        let problem = await attempt { try await self.search.write(value, as: self.kind, to: place.id) }
        await refresh()
        return problem
    }

    public func isHeld(_ place: FoundPlace) -> Bool {
        held.contains { $0.id == place.id }
    }

    /// Keeps the place at a value for as long as the game runs.
    public func hold(_ place: FoundPlace, at value: String) async -> Reason? {
        let problem = await attempt { try await self.search.hold(value, as: self.kind, at: place.id) }
        await refresh()
        return problem
    }

    public func release(_ place: FoundPlace.ID) async {
        failure = await attempt { try await self.search.release(place) }
        await refresh()
    }

    /// Saves "keep this place at this value" as a cheat of the player's own, turned on, which the
    /// running game takes over from a hold at once. Returns what is wrong with the name or value.
    public func saveCheat(named name: String, holding value: String, at place: FoundPlace) async -> Reason? {
        guard let library = services.cheats, let build = await services.installer.state(of: title).current?.artifact.gameBuild else { return .notInstalled }
        let problem = await attempt {
            let code = try self.search.cheatCode(holding: value, as: self.kind, at: place.id)
            try await library.save(CheatDraft(name: name, code: code), replacing: nil, of: self.title, build: build)
            try await library.turn(name, on: true, of: self.title, build: build)
            await self.services.sessions.cheatsChanged(of: self.title)
            try await self.search.release(place.id)
        }
        await refresh()
        return problem
    }

    private func list() async throws(Reason) {
        held = try await search.held()
        guard let state, state.kept > 0, state.kept <= Self.listed else {
            places = []
            return
        }
        places = try await search.places(from: 0, count: Self.listed)
    }

    private func settleComparison() {
        if !comparisons.contains(comparison) { comparison = .equal }
    }
}
