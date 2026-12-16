import Foundation
import PotooInterface

/// Albums in memory on one device. `export` plays a game saving a screenshot.
public actor FakeMedia: Media {
    private let root: URL
    private var kept: [MediaID: MediaItem] = [:]
    private let hub = EventHub<TitleID>()

    public init(root: URL) {
        self.root = root
    }

    public func folder(of title: TitleID) -> URL {
        root.appendingPathComponent(title.rawValue, isDirectory: true)
    }

    public func items(of title: TitleID?) -> [MediaItem] {
        kept.values.filter { title == nil || $0.title == title }.sorted { $0.captured > $1.captured }
    }

    @discardableResult
    public func export(_ name: String, of title: TitleID, at captured: Date = Date()) -> MediaItem {
        let item = MediaItem(id: MediaID("\(title.rawValue)/\(name)"), kind: .screenshot, title: title, captured: captured, location: folder(of: title).appendingPathComponent(name))
        kept[item.id] = item
        hub.send(title)
        return item
    }

    public func remove(_ id: MediaID) throws(Reason) {
        guard let item = kept.removeValue(forKey: id) else { throw .notFound }
        hub.send(item.title)
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }
}
