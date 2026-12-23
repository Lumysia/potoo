import Foundation
import Observation
import PotooInterface

@Observable
public final class ValueSearchModel {
    public let title: TitleID
    public var kind: ValueKind = .whole32
    public var comparison: ValueComparison = .equal
    public var text = ""
    public private(set) var state: ValueSearchState?
    public private(set) var places: [FoundPlace] = []
    public private(set) var held: [HeldPlace] = []
    public private(set) var isSearching = false
    public private(set) var isLoaded = false
    public var failure: Reason?

    public static let listed = 50

    private let search: any ValueSearch
    private let services: AppServices

    public init(title: TitleID, search: any ValueSearch, services: AppServices) {
        self.title = title
        self.search = search
        self.services = services
    }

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

    public func hold(_ place: FoundPlace, at value: String) async -> Reason? {
        let problem = await attempt { try await self.search.hold(value, as: self.kind, at: place.id) }
        await refresh()
        return problem
    }

    public func release(_ place: FoundPlace.ID) async {
        failure = await attempt { try await self.search.release(place) }
        await refresh()
    }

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
