import Foundation
import PotooInterface

struct UnbuiltMedia: Media {
    func items(of title: TitleID?) async -> [MediaItem] { [] }
    func collect(from folder: URL, session: SessionID, title: TitleID) async throws(Reason) -> [MediaItem] { [] }
    func share(_ item: MediaID, with person: PersonID) async throws(Reason) { throw .unsupported }
    func remove(_ item: MediaID) async throws(Reason) { throw .unsupported }
    func changes() -> AsyncStream<MediaID> { AsyncStream { $0.finish() } }
}
