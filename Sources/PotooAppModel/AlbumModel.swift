import Foundation
import Observation
import PotooInterface

/// A game's album: the screenshots and recordings its sessions took, newest first.
@MainActor
@Observable
public final class AlbumModel {
    public let title: TitleID
    public private(set) var items: [MediaItem] = []
    public private(set) var isLoaded = false
    public var failure: Reason?
    private let media: any Media

    public init(title: TitleID, services: AppServices) {
        self.title = title
        media = services.media
    }

    public func follow() async {
        let changes = media.changes()
        await reload()
        for await changed in changes where changed == title { await reload() }
    }

    public func reload() async {
        items = await media.items(of: title)
        isLoaded = true
    }

    public func remove(_ item: MediaItem) async {
        failure = await attempt { try await self.media.remove(item.id) }
        await reload()
    }
}
