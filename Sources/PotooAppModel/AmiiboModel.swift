import Foundation
import Observation
import PotooInterface

typealias AmiiboReader = (URL) async throws(Reason) -> Void

@Observable
public final class AmiiboModel {
    public let title: TitleID?
    public private(set) var picked: TitleID?
    public private(set) var games: (mine: [AmiiboGame], others: [AmiiboGame]) = ([], [])
    public private(set) var collection: [StoredAmiibo] = []
    public private(set) var catalog = AmiiboCatalog()
    public private(set) var isLoaded = false
    public private(set) var isFetching = false
    public private(set) var generating: Progress?
    public private(set) var scanned: StoredAmiibo?
    public var search = ""
    public var failure: Reason?
    var reader: AmiiboReader?

    public struct Progress: Hashable, Sendable {
        public var done: Int
        public var total: Int
    }

    public struct Entry: Hashable, Identifiable, Sendable {
        public var figure: AmiiboFigure
        public var owned: StoredAmiibo?
        public var id: AmiiboFigure.ID { figure.id }
    }

    private let library: any AmiiboLibrary
    private let gameLibrary: (any GameLibrary)?

    init(title: TitleID?, library: any AmiiboLibrary, games: (any GameLibrary)? = nil, reader: AmiiboReader? = nil) {
        self.title = title
        self.library = library
        gameLibrary = games
        self.reader = reader
    }

    public var game: TitleID? { title ?? picked }
    public private(set) var gameName: String?
    public var canScan: Bool { reader != nil }

    public var listsNoneForGame: Bool {
        game != nil && !catalog.figures.isEmpty && catalog.forGame.isEmpty
    }

    public func pick(_ game: TitleID?) async {
        picked = game
        await reload()
    }

    public var forGame: [Entry] {
        entries(of: catalog.forGame)
    }

    public var ofFamily: [Entry] {
        entries(of: catalog.family?.figures ?? [])
    }

    public func folded(_ entries: [Entry]) -> [FoldedRow<Entry>] {
        folded(entries, figure: \.figure, name: \.figure.name)
    }

    public func folded(_ amiibo: [StoredAmiibo]) -> [FoldedRow<StoredAmiibo>] {
        folded(amiibo, figure: \.figure, name: \.name)
    }

    public func folded(_ figures: [AmiiboFigure]) -> [FoldedRow<AmiiboFigure>] {
        folded(figures, figure: { $0 }, name: \.name)
    }

    private func folded<Item>(_ items: [Item], figure: @escaping (Item) -> AmiiboFigure?, name: (Item) -> String) -> [FoldedRow<Item>] {
        search.isEmpty ? AmiiboCatalog().folded(items, figure: figure, name: name) : items.map { .item($0) }
    }

    private func entries(of figures: Set<AmiiboFigure.ID>) -> [Entry] {
        let held = heldFigures
        return catalog.figures.filter { figures.contains($0.id) && kept($0) }.map { Entry(figure: $0, owned: held[$0.id]) }
    }

    private func leads(_ figure: AmiiboFigure) -> Bool {
        catalog.forGame.contains(figure.id) || catalog.family?.figures.contains(figure.id) == true
    }

    public var missingForGame: [AmiiboFigure] {
        let held = heldFigures
        return catalog.figures.filter { catalog.forGame.contains($0.id) && held[$0.id] == nil }
    }

    public var owned: [StoredAmiibo] {
        collection.filter { amiibo in
            !(amiibo.figure.map(leads) ?? false) && (matches(amiibo.name) || matches(amiibo.figure?.detail ?? ""))
        }
    }

    public var others: [AmiiboFigure] {
        guard picked == nil else { return [] }
        let held = heldFigures
        return catalog.figures.filter { !leads($0) && held[$0.id] == nil && kept($0) }
    }

    private var heldFigures: [AmiiboFigure.ID: StoredAmiibo] {
        Dictionary(collection.compactMap { amiibo in amiibo.figure.map { ($0.id, amiibo) } }, uniquingKeysWith: { first, _ in first })
    }

    private func kept(_ figure: AmiiboFigure) -> Bool {
        matches(figure.name) || matches(figure.detail)
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedStandardContains(search)
    }

    public func load() async {
        await reload()
        await fetch(anew: false)
    }

    public func refresh() async {
        await fetch(anew: true)
    }

    public func generate(_ figure: AmiiboFigure) async {
        await adding { try await self.library.add(figure.id) }
    }

    public func generateMissing() async {
        let missing = missingForGame
        guard !missing.isEmpty, generating == nil else { return }
        generating = Progress(done: 0, total: missing.count)
        for figure in missing {
            failure = await attempt { _ = try await self.library.add(figure.id) }
            guard failure == nil, !Task.isCancelled else { break }
            generating?.done += 1
        }
        generating = nil
        await reload()
    }

    public func add(file: URL) async {
        await adding { try await self.library.add(file: file) }
    }

    public func remove(_ amiibo: StoredAmiibo) async {
        failure = await attempt { try await self.library.remove(amiibo.id) }
        if scanned?.id == amiibo.id { scanned = nil }
        await reload()
    }

    public func scan(_ amiibo: StoredAmiibo) async {
        guard let reader else { return }
        failure = await attempt { try await reader(amiibo.file) }
        guard failure == nil else { return }
        scanned = amiibo
        await library.used(amiibo.id)
        await reload()
    }

    private func adding(_ add: () async throws -> StoredAmiibo) async {
        var added: StoredAmiibo?
        failure = await attempt { added = try await add() }
        await reload()
        if let added { await scan(added) }
    }

    private func fetch(anew: Bool) async {
        isFetching = true
        let problem = await attempt { try await self.library.fetchCatalog(anew: anew) }
        isFetching = false
        await reload()
        if anew || catalog.checked == nil { failure = problem }
    }

    private func reload() async {
        do throws(Reason) {
            collection = try await library.collection()
        } catch {
            failure = error
        }
        catalog = await library.catalog(for: game)
        let inLibrary = Set(((try? await gameLibrary?.items()) ?? []).map(\.entry.title))
        games = (catalog.games.filter { inLibrary.contains($0.id) }, catalog.games.filter { !inLibrary.contains($0.id) })
        if let game {
            gameName = await gameLibrary?.item(game)?.entry.name.resolved() ?? catalog.games.first { $0.id == game }?.name
        } else {
            gameName = nil
        }
        isLoaded = true
    }
}
