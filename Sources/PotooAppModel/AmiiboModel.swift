import Foundation
import Observation
import PotooInterface

/// The amiibo page: the player's collection, and the catalog to add from. Opened for a game, it
/// lists the figures that game reads first; opened on its own, the player may pick a game and
/// see only that game's figures.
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
    /// How far making every figure of the game has come, while it runs.
    public private(set) var generating: Progress?
    /// How many amiibo the last "generate all" made, until the page says so.
    public private(set) var generated: Int?
    public var search = ""
    public var failure: Reason?

    public struct Progress: Hashable, Sendable {
        public var done: Int
        public var total: Int
    }

    private let library: any AmiiboLibrary
    private let gameLibrary: (any GameLibrary)?

    public init(title: TitleID?, library: any AmiiboLibrary, games: (any GameLibrary)? = nil) {
        self.title = title
        self.library = library
        gameLibrary = games
    }

    /// The game whose figures lead the page.
    public var game: TitleID? { title ?? picked }
    /// That game's name, from the library or else the catalog; nil when neither knows it.
    public private(set) var gameName: String?

    /// The catalog is here and lists no figure for the page's game: the game may read none, or
    /// the catalog may not know the game. The page says so instead of showing nothing.
    public var listsNoneForGame: Bool {
        game != nil && !catalog.figures.isEmpty && catalog.forGame.isEmpty
    }

    /// Shows only the figures `game` reads, or the whole catalog again for nil.
    public func pick(_ game: TitleID?) async {
        picked = game
        generated = nil
        await reload()
    }

    /// The collection's amiibo the search keeps.
    public var owned: [StoredAmiibo] {
        collection.filter { matches($0.name) || matches($0.figure?.series ?? "") }
    }

    /// Catalog figures the game reads that aren't in the collection yet.
    public var forGame: [AmiiboFigure] {
        addable.filter { catalog.forGame.contains($0.id) }
    }

    /// Every other catalog figure not in the collection; none while a picked game narrows the page.
    public var others: [AmiiboFigure] {
        picked == nil ? addable.filter { !catalog.forGame.contains($0.id) } : []
    }

    private var addable: [AmiiboFigure] {
        let held = Set(collection.compactMap(\.figure?.id))
        return catalog.figures.filter { !held.contains($0.id) && (matches($0.name) || matches($0.series)) }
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

    public func add(_ figure: AmiiboFigure) async -> StoredAmiibo? {
        await adding { try await self.library.add(figure.id) }
    }

    /// Makes an amiibo for every figure the game reads that the collection lacks, whatever the
    /// search shows, and stops at the first one that fails.
    public func generateAllForGame() async {
        let held = Set(collection.compactMap(\.figure?.id))
        let missing = catalog.figures.filter { catalog.forGame.contains($0.id) && !held.contains($0.id) }
        guard !missing.isEmpty, generating == nil else { return }
        generated = nil
        generating = Progress(done: 0, total: missing.count)
        var made = 0
        for figure in missing {
            failure = await attempt { _ = try await self.library.add(figure.id) }
            guard failure == nil, !Task.isCancelled else { break }
            made += 1
            generating?.done = made
        }
        generating = nil
        generated = made
        await reload()
    }

    public func add(file: URL) async -> StoredAmiibo? {
        await adding { try await self.library.add(file: file) }
    }

    public func remove(_ amiibo: StoredAmiibo) async {
        failure = await attempt { try await self.library.remove(amiibo.id) }
        await reload()
    }

    public func used(_ amiibo: StoredAmiibo) async {
        await library.used(amiibo.id)
        await reload()
    }

    private func adding(_ add: () async throws -> StoredAmiibo) async -> StoredAmiibo? {
        var added: StoredAmiibo?
        failure = await attempt { added = try await add() }
        await reload()
        return added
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
        let inLibrary = Set((await gameLibrary?.items() ?? []).map { $0.entry.title.rawValue.uppercased() })
        games = (catalog.games.filter { inLibrary.contains($0.id.rawValue.uppercased()) }, catalog.games.filter { !inLibrary.contains($0.id.rawValue.uppercased()) })
        if let game {
            gameName = await gameLibrary?.item(game)?.entry.name ?? catalog.games.first { $0.id.rawValue.uppercased() == game.rawValue.uppercased() }?.name
        } else {
            gameName = nil
        }
        isLoaded = true
    }
}
