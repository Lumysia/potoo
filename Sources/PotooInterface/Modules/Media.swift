import Foundation

public struct MediaItem: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case screenshot
        case recording
    }

    public var id: MediaID
    public var kind: Kind
    public var title: TitleID
    public var session: SessionID?
    public var captured: Date
    public var location: URL

    public init(id: MediaID = .random(), kind: Kind, title: TitleID, session: SessionID?, captured: Date, location: URL) {
        self.id = id
        self.kind = kind
        self.title = title
        self.session = session
        self.captured = captured
        self.location = location
    }
}

/// Screenshots and recordings the engine exported, tied to their sessions.
public protocol Media: Sendable {
    func items(of title: TitleID?) async -> [MediaItem]
    /// Takes in what a session exported into `folder`.
    func collect(from folder: URL, session: SessionID, title: TitleID) async throws(Reason) -> [MediaItem]
    func share(_ item: MediaID, with person: PersonID) async throws(Reason)
    func remove(_ item: MediaID) async throws(Reason)
    func changes() -> AsyncStream<MediaID>
}
