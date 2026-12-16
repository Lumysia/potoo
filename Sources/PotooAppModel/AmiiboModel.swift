import Foundation
import Observation
import PotooInterface

/// The amiibo page: the player's collection, and the catalog to add from. Opened for a game, it
/// lists the figures that game reads first.
@Observable
public final class AmiiboModel {
    public let title: TitleID?
    public private(set) var collection: [StoredAmiibo] = []
    public private(set) var catalog = AmiiboCatalog()
    public private(set) var isLoaded = false
    public private(set) var isFetching = false
    public var search = ""
    public var failure: Reason?

    private let library: any AmiiboLibrary

    public init(title: TitleID?, library: any AmiiboLibrary) {
        self.title = title
        self.library = library
    }

    /// The collection's amiibo the search keeps.
    public var owned: [StoredAmiibo] {
        collection.filter { matches($0.name) || matches($0.figure?.series ?? "") }
    }

    /// Catalog figures the game reads that aren't in the collection yet.
    public var forGame: [AmiiboFigure] {
        addable.filter { catalog.forGame.contains($0.id) }
    }

    /// Every other catalog figure not in the collection.
    public var others: [AmiiboFigure] {
        addable.filter { !catalog.forGame.contains($0.id) }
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
        catalog = await library.catalog(for: title)
        isLoaded = true
    }
}
