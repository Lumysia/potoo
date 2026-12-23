import Foundation

/// A figure the amiibo catalog knows.
public struct AmiiboFigure: Hashable, Sendable, Identifiable {
    /// The figure's own id, the same on every copy of it.
    public var id: String
    public var name: String
    /// The line of figures it belongs to, such as "Animal Crossing".
    public var series: String
    /// Where its picture is fetched from when a row shows it.
    public var picture: URL?

    public init(id: String, name: String, series: String = "", picture: URL? = nil) {
        self.id = id
        self.name = name
        self.series = series
        self.picture = picture
    }
}

/// An amiibo in the player's collection: a file a game's reader can be shown.
public struct StoredAmiibo: Hashable, Sendable, Identifiable {
    /// The file's name in the collection.
    public var id: String
    public var name: String
    public var file: URL
    /// The catalog's figure for it, when the catalog knows the figure.
    public var figure: AmiiboFigure?

    public init(id: String, name: String, file: URL, figure: AmiiboFigure? = nil) {
        self.id = id
        self.name = name
        self.file = file
        self.figure = figure
    }
}

/// A game the catalog knows amiibo for.
public struct AmiiboGame: Hashable, Sendable, Identifiable {
    public var id: TitleID
    public var name: String

    public init(id: TitleID, name: String) {
        self.id = id
        self.name = name
    }
}

/// The catalog as a page shows it.
public struct AmiiboCatalog: Hashable, Sendable {
    /// Every figure, by name.
    public var figures: [AmiiboFigure]
    /// The figures the asked-about game reads.
    public var forGame: Set<AmiiboFigure.ID>
    /// Every game the catalog knows amiibo for, by name; ids are written in capitals.
    public var games: [AmiiboGame]
    /// When the catalog was last compared with its source; nil when never fetched.
    public var checked: Date?

    public init(figures: [AmiiboFigure] = [], forGame: Set<AmiiboFigure.ID> = [], games: [AmiiboGame] = [], checked: Date? = nil) {
        self.figures = figures
        self.forGame = forGame
        self.games = games
        self.checked = checked
    }
}

/// The player's amiibo. The collection is shared files, the same on every device of the person;
/// the catalog of figures is looked up at a public source by each device and kept as a stamped
/// copy. An amiibo added from the catalog is made on the device from the figure's id. Every game
/// is handed the collection at launch, so the engine's own amiibo menu can offer its figures.
public protocol AmiiboLibrary: LaunchOverlays {
    /// The collection, the one used last first.
    func collection() async throws(Reason) -> [StoredAmiibo]
    /// The stored catalog, with the figures `title` reads marked; never asks the source.
    func catalog(for title: TitleID?) async -> AmiiboCatalog
    /// Compares the catalog with its source. Unless `anew`, a copy compared within the last day stands.
    func fetchCatalog(anew: Bool) async throws(Reason)
    /// Puts a catalog figure into the collection, or finds it there.
    func add(_ figure: AmiiboFigure.ID) async throws(Reason) -> StoredAmiibo
    /// Copies the player's own amiibo file into the collection. `notAmiibo` when it isn't one.
    func add(file: URL) async throws(Reason) -> StoredAmiibo
    func remove(_ amiibo: StoredAmiibo.ID) async throws(Reason)
    /// Notes that an amiibo was just used, so it leads the collection.
    func used(_ amiibo: StoredAmiibo.ID) async
}
