import Foundation
import PotooInterface

struct UnbuiltBuildClient: BuildServiceClient {
    func hosts() async -> [BuildHost] { [] }
    func catalog(of host: PersonID) async -> HostCatalog? { nil }
    func submit(_ request: BuildRequest, to host: PersonID, attachments: [URL]) async throws(Reason) { throw .unsupported }
    func cancel(_ request: BuildRequestID) async throws(Reason) { throw .unsupported }
    func updates(of request: BuildRequestID) -> AsyncStream<BuildUpdate> { AsyncStream { $0.finish() } }
    func pipelineUpdates() -> AsyncStream<PipelineUpdate> { AsyncStream { $0.finish() } }
    func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) { throw .unsupported }
    func fetchCover(_ cover: Digest, from host: PersonID, to destination: URL) async throws(Reason) { throw .unsupported }
    func verify(_ chunk: Chunk, at file: URL) async throws(Reason) -> Bool { throw .unsupported }
    func reportHeld(_ chunks: HeldChunks, to host: PersonID) async throws(Reason) {}
    func captureRequests() -> AsyncStream<CaptureRequest> { AsyncStream { $0.finish() } }
    func submit(_ result: CaptureResult, files: [URL]) async throws(Reason) { throw .unsupported }
    func changes() -> AsyncStream<BuildClientChange> { AsyncStream { $0.finish() } }
}

struct UnbuiltWorkshop: Workshop {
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

struct UnbuiltMedia: Media {
    func items(of title: TitleID?) async -> [MediaItem] { [] }
    func collect(from folder: URL, session: SessionID, title: TitleID) async throws(Reason) -> [MediaItem] { [] }
    func share(_ item: MediaID, with person: PersonID) async throws(Reason) { throw .unsupported }
    func remove(_ item: MediaID) async throws(Reason) { throw .unsupported }
    func changes() -> AsyncStream<MediaID> { AsyncStream { $0.finish() } }
}
