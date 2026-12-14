import Foundation
import PotooInterface

nonisolated struct UnbuiltWorkshop: Workshop {
    func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] { [] }
    func items(for title: TitleID?) async -> [WorkshopItem] { [] }
    func publish(_ entry: WorkshopEntry, files: [URL], to audience: Audience) async throws(Reason) -> WorkshopEntry { throw .unsupported }
    func withdraw(_ entry: WorkshopEntryID) async throws(Reason) { throw .unsupported }
    func subscribe(_ entry: WorkshopEntryID) async throws(Reason) { throw .unsupported }
    func unsubscribe(_ entry: WorkshopEntryID) async throws(Reason) { throw .unsupported }
    func modSet(_ entries: [WorkshopEntryID], for title: TitleID, build: GameBuildID) async throws(Reason) -> [ModSelection] {
        guard entries.isEmpty else { throw .unsupported }
        return []
    }
    func files(of selection: ModSelection) async throws(Reason) -> [URL] { throw .unsupported }
    func changes() -> AsyncStream<WorkshopChange> { AsyncStream { $0.finish() } }
}

nonisolated struct UnbuiltMedia: Media {
    func items(of title: TitleID?) async -> [MediaItem] { [] }
    func collect(from folder: URL, session: SessionID, title: TitleID) async throws(Reason) -> [MediaItem] { [] }
    func share(_ item: MediaID, with person: PersonID) async throws(Reason) { throw .unsupported }
    func remove(_ item: MediaID) async throws(Reason) { throw .unsupported }
    func changes() -> AsyncStream<MediaID> { AsyncStream { $0.finish() } }
}
