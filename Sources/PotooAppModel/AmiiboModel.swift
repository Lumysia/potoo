import Foundation
import Observation
import PotooInterface

/// Holds an amiibo file to a running game's reader.
typealias AmiiboReader = (URL) async throws(Reason) -> Void

/// The amiibo page: the player's collection, and the catalog to add from. Opened for a game, it
/// leads with every figure that game reads, the ones in the collection marked; opened on its own,
/// the player may pick a game and see only that game's figures. Where a game that reads amiibo is
/// running, the page holds the collection's amiibo to its reader.
@Observable
public final class AmiiboModel {
    /// The game the page was opened for; nil on the page that keeps the collection.
    public let title: TitleID?
    /// The game picked on the page opened for none.
    public private(set) var picked: TitleID?
    /// The catalog's games that are in the player's library, then the rest.
    public private(set) var games: (mine: [AmiiboGame], others: [AmiiboGame]) = ([], [])
    public private(set) var collection: [StoredAmiibo] = []
    public private(set) var catalog = AmiiboCatalog()
    public private(set) var isLoaded = false
    public private(set) var isFetching = false
    /// How far making the game's missing figures has come, while it runs.
    public private(set) var generating: Progress?
    /// The amiibo this page last held to the game's reader.
    public private(set) var scanned: StoredAmiibo?
    public var search = ""
    public var failure: Reason?
    /// Set while a game of this page is running and can read an amiibo.
    var reader: AmiiboReader?

    public struct Progress: Hashable, Sendable {
        public var done: Int
        public var total: Int
    }

    /// A figure the page's game reads, with the collection's amiibo of it when there is one.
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

    /// The game whose figures lead the page.
    public var game: TitleID? { title ?? picked }
    /// That game's name, from the library or else the catalog; nil when neither knows it.
    public private(set) var gameName: String?
    /// Whether choosing an amiibo holds it to a running game's reader.
    public var canScan: Bool { reader != nil }

    /// The catalog is here and lists no figure for the page's game: the game may read none, or
    /// the catalog may not know the game. The page says so instead of showing nothing.
    public var listsNoneForGame: Bool {
        game != nil && !catalog.figures.isEmpty && catalog.forGame.isEmpty
    }

    /// Shows only the figures `game` reads, or the whole catalog again for nil.
    public func pick(_ game: TitleID?) async {
        picked = game
        await reload()
    }

    /// Every figure the game reads that the search keeps, in the catalog's order, with the
    /// collection's amiibo of each it holds.
    public var forGame: [Entry] {
        let held = heldFigures
        return catalog.figures.filter { catalog.forGame.contains($0.id) && kept($0) }.map { Entry(figure: $0, owned: held[$0.id]) }
    }

    /// The figures the game reads that the collection lacks, whatever the search shows.
    public var missingForGame: [AmiiboFigure] {
        let held = heldFigures
        return catalog.figures.filter { catalog.forGame.contains($0.id) && held[$0.id] == nil }
    }

    /// The collection's amiibo the search keeps, but for those of figures the game reads, which
    /// `forGame` lists.
    public var owned: [StoredAmiibo] {
        collection.filter { amiibo in
            !(amiibo.figure.map { catalog.forGame.contains($0.id) } ?? false) && (matches(amiibo.name) || matches(amiibo.figure?.series ?? ""))
        }
    }

    /// Every other catalog figure not in the collection; none while a picked game narrows the page.
    public var others: [AmiiboFigure] {
        guard picked == nil else { return [] }
        let held = heldFigures
        return catalog.figures.filter { !catalog.forGame.contains($0.id) && held[$0.id] == nil && kept($0) }
    }

    /// The collection's amiibo by figure, the one used last for a figure held twice.
    private var heldFigures: [AmiiboFigure.ID: StoredAmiibo] {
        Dictionary(collection.compactMap { amiibo in amiibo.figure.map { ($0.id, amiibo) } }, uniquingKeysWith: { first, _ in first })
    }

    private func kept(_ figure: AmiiboFigure) -> Bool {
        matches(figure.name) || matches(figure.series)
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedStandardContains(search)
    }

    public func load() async {
        await reload()
        await fetch(anew: false)
    }

    /// Compares the catalog with its source now, whatever the copy's age.
    public func refresh() async {
        await fetch(anew: true)
    }

    /// Makes the figure's amiibo on this device and, while a game can read it, holds it to the reader.
    public func generate(_ figure: AmiiboFigure) async {
        await adding { try await self.library.add(figure.id) }
    }

    /// Makes an amiibo for every figure the game reads that the collection lacks, whatever the
    /// search shows, and stops at the first one that fails.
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

    /// Copies the player's own amiibo file into the collection and, while a game can read it,
    /// holds it to the reader.
    public func add(file: URL) async {
        await adding { try await self.library.add(file: file) }
    }

    public func remove(_ amiibo: StoredAmiibo) async {
        failure = await attempt { try await self.library.remove(amiibo.id) }
        if scanned?.id == amiibo.id { scanned = nil }
        await reload()
    }

    /// Holds an amiibo to the running game's reader, and puts it first in the collection.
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
        collection = await library.collection()
        catalog = await library.catalog(for: game)
        let inLibrary = Set(((try? await gameLibrary?.items()) ?? []).map { $0.entry.title.rawValue.uppercased() })
        games = (catalog.games.filter { inLibrary.contains($0.id.rawValue.uppercased()) }, catalog.games.filter { !inLibrary.contains($0.id.rawValue.uppercased()) })
        if let game {
            gameName = await gameLibrary?.item(game)?.entry.name.resolved() ?? catalog.games.first { $0.id.rawValue.uppercased() == game.rawValue.uppercased() }?.name
        } else {
            gameName = nil
        }
        isLoaded = true
    }
}
