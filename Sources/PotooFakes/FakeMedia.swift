import Foundation
import PotooInterface

/// Screenshots and recordings on one device.
public actor FakeMedia: Media {
    private let world: FakeWorld
    private let person: PersonID
    private var kept: [MediaID: MediaItem] = [:]
    public private(set) var sharedWith: [MediaID: [PersonID]] = [:]
    private let hub = EventHub<MediaID>()

    public init(world: FakeWorld, person: PersonID) {
        self.world = world
        self.person = person
    }

    public func items(of title: TitleID?) async -> [MediaItem] {
        kept.values.filter { title == nil || $0.title == title }.sorted { $0.captured > $1.captured }
    }

    public func collect(from folder: URL, session: SessionID, title: TitleID) async throws(Reason) -> [MediaItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let items = files.sorted { $0.path < $1.path }.map { url in
            MediaItem(kind: url.pathExtension == "mp4" ? .recording : .screenshot, title: title, session: session, captured: Date(), location: url)
        }
        for item in items {
            kept[item.id] = item
            hub.send(item.id)
        }
        return items
    }

    public func share(_ id: MediaID, with friend: PersonID) async throws(Reason) {
        guard let item = kept[id], let data = FileManager.default.contents(atPath: item.location.path) else { throw .notFound }
        _ = await world.put(data)
        sharedWith[id, default: []].append(friend)
        hub.send(id)
    }

    public func remove(_ id: MediaID) async throws(Reason) {
        guard kept.removeValue(forKey: id) != nil else { throw .notFound }
        hub.send(id)
    }

    public nonisolated func changes() -> AsyncStream<MediaID> {
        hub.subscribe()
    }
}
