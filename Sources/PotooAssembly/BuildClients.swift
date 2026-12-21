import Foundation
import PotooBuildClient
import PotooBuildFolder
import PotooInterface

/// Burrow hosts and build folders side by side: a host is in exactly one of them, a request goes
/// where its host is, and a chunk belongs to the side whose ids its digest has.
struct BuildClients: BuildServiceClient {
    let burrow: BurrowBuildClient
    let folders: FolderBuildClient

    func hosts() async -> [BuildHost] {
        await burrow.hosts() + folders.hosts()
    }

    func catalog(of host: PersonID) async -> HostCatalog? {
        if let catalog = await folders.catalog(of: host) { return catalog }
        return await burrow.catalog(of: host)
    }

    func submit(_ request: BuildRequest, to host: PersonID, attachments: [URL]) async throws(Reason) {
        try await side(of: host).submit(request, to: host, attachments: attachments)
    }

    func cancel(_ request: BuildRequestID) async throws(Reason) {
        try await folders.cancel(request)
        do {
            try await burrow.cancel(request)
        } catch .notFound {
            return
        }
    }

    func updates(of request: BuildRequestID) -> AsyncStream<BuildUpdate> {
        Self.merged([burrow.updates(of: request), folders.updates(of: request)]) { if case .finished = $0 { true } else { false } }
    }

    func pipelineUpdates() -> AsyncStream<PipelineUpdate> {
        Self.merged([burrow.pipelineUpdates(), folders.pipelineUpdates()])
    }

    func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) {
        try await side(of: chunk.digest).fetch(chunk, of: request, to: destination, progress: progress)
    }

    func allowRelay(for request: BuildRequestID) async {
        await burrow.allowRelay(for: request)
    }

    func fetchCover(_ cover: CoverImage, from host: PersonID, to destination: URL) async throws(Reason) {
        try await side(of: host).fetchCover(cover, from: host, to: destination)
    }

    func verify(_ chunk: Chunk, at file: URL) async throws(Reason) -> Bool {
        try await side(of: chunk.digest).verify(chunk, at: file)
    }

    func reportHeld(_ chunks: HeldChunks, to host: PersonID) async throws(Reason) {
        try await side(of: host).reportHeld(chunks, to: host)
    }

    func captureRequests() -> AsyncStream<CaptureRequest> {
        Self.merged([burrow.captureRequests(), folders.captureRequests()])
    }

    func submit(_ result: CaptureResult, files: [URL]) async throws(Reason) {
        try await burrow.submit(result, files: files)
    }

    func removeBuildFolder(_ host: PersonID) async throws(Reason) {
        try await folders.removeBuildFolder(host)
    }

    func changes() -> AsyncStream<BuildClientChange> {
        Self.merged([burrow.changes(), folders.changes()])
    }

    private func side(of host: PersonID) async -> any BuildServiceClient {
        await folders.catalog(of: host) != nil ? folders : burrow
    }

    private func side(of chunk: Digest) -> any BuildServiceClient {
        BurrowBuildClient.recognizes(chunk) ? burrow : folders
    }

    private static func merged<Element: Sendable>(_ streams: [AsyncStream<Element>], endsAfter last: @escaping @Sendable (Element) -> Bool = { _ in false }) -> AsyncStream<Element> {
        let (merged, continuation) = AsyncStream.makeStream(of: Element.self)
        let task = Task {
            await withTaskGroup(of: Bool.self) { group in
                for stream in streams {
                    group.addTask {
                        for await element in stream {
                            continuation.yield(element)
                            if last(element) { return true }
                        }
                        return false
                    }
                }
                for await ended in group where ended {
                    group.cancelAll()
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return merged
    }
}
