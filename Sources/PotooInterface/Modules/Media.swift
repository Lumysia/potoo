import Foundation

/// A screenshot or recording in a game's album.
public struct MediaItem: Hashable, Identifiable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case screenshot
        case recording
    }

    public var id: MediaID
    public var kind: Kind
    public var title: TitleID
    public var captured: Date
    public var location: URL

    public init(id: MediaID, kind: Kind, title: TitleID, captured: Date, location: URL) {
        self.id = id
        self.kind = kind
        self.title = title
        self.captured = captured
        self.location = location
    }
}

/// The albums: one folder of screenshots and recordings per game, which the game's sessions
/// write into and the player browses, shares from and deletes in. The files are the album;
/// nothing else lists them.
public protocol Media: Sendable {
    /// The folder a session of this game exports its screenshots and recordings into
    /// (`SessionPlan.album`), made if missing.
    func folder(of title: TitleID) async throws(Reason) -> URL
    /// An album's items, or every album's for nil, newest first.
    func items(of title: TitleID?) async -> [MediaItem]
    func remove(_ item: MediaID) async throws(Reason)
    /// The games whose album gained or lost an item.
    func changes() -> AsyncStream<TitleID>
}
