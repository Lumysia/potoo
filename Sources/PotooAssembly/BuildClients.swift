import BurrowCore
import Foundation
import PotooBuildClient
import PotooBuildFolder
import PotooInterface

/// Building through the open player's Burrow, through the Burrow of a player who left while it
/// still brings what they asked for, and from this device's build folders.
actor BuildClients: BuildServiceClient {
    enum Carrier: Hashable {
        case folder
        case player(PlayerID)
    }

    private struct Side {
        let player: PlayerID?
        let client: BurrowBuildClient
        var burrow: Burrow?
        var pipelines: Task<Void, Never>?
    }

    private let folders: FolderBuildClient
    private let makeClient: @Sendable () -> BurrowBuildClient
    private var playing: Side
    private var staying: [Side] = []
    private var changesFollower: Task<Void, Never>?
    private let hub = EventHub<BuildClientChange>()
    private let pipelines = ReplayLog<PipelineUpdate>(supersedes: ==)

    init(folders: FolderBuildClient, burrow makeClient: @escaping @Sendable () -> BurrowBuildClient) {
        self.folders = folders
        self.makeClient = makeClient
        playing = Side(player: nil, client: makeClient())
    }

    /// Returns the player's Burrow when it is still open from before, since one identity must
    /// never be open twice.
    func enter(_ player: PlayerID) -> Burrow? {
        if let index = staying.firstIndex(where: { $0.player == player }) {
            playing = staying.remove(at: index)
        } else {
            let client = makeClient()
            playing = Side(player: player, client: client, pipelines: Task { [pipelines] in
                for await update in client.pipelineUpdates() { pipelines.append(update) }
            })
        }
        let changes = playing.client.changes()
        changesFollower?.cancel()
        changesFollower = Task { [hub] in
            for await change in changes { hub.send(change) }
        }
        return playing.burrow
    }

    func connect(_ burrow: Burrow, of player: PlayerID) async -> Bool {
        guard playing.player == player else { return false }
        playing.burrow = burrow
        await playing.client.connect(burrow)
        return true
    }

    func leave(stayingOpen: Bool) async {
        let left = playing
        changesFollower?.cancel()
        changesFollower = nil
        playing = Side(player: nil, client: makeClient())
        if stayingOpen { staying.append(left) } else { await close(left) }
    }

    /// Closes the Burrow of every player who left, besides `players`.
    func keepOpen(_ players: Set<PlayerID>) async {
        let ending = staying.filter { side in side.player.map { !players.contains($0) } ?? true }
        staying.removeAll { side in ending.contains { $0.player == side.player } }
        for side in ending { await close(side) }
    }

    var playersStaying: Set<PlayerID> { Set(staying.compactMap(\.player)) }

    private func close(_ side: Side) async {
        side.pipelines?.cancel()
        await side.client.disconnect()
        await side.burrow?.close()
    }

    func carriers(of requests: Set<BuildRequestID>) async -> [BuildRequestID: Carrier] {
        var carriers: [BuildRequestID: Carrier] = [:]
        for request in requests {
            if await folders.hasAsked(request) {
                carriers[request] = .folder
            } else if let player = await side(asking: request)?.player {
                carriers[request] = .player(player)
            }
        }
        return carriers
    }

    func hosts() async -> [BuildHost] {
        await playing.client.hosts() + folders.hosts()
    }

    func catalog(of host: PersonRef) async -> HostCatalog? {
        if let catalog = await folders.catalog(of: host) { return catalog }
        return await playing.client.catalog(of: host)
    }

    func submit(_ request: BuildRequest, to host: PersonRef, attachments: [URL]) async throws(Reason) {
        try await client(reaching: host).submit(request, to: host, attachments: attachments)
    }

    func cancel(_ request: BuildRequestID) async throws(Reason) {
        try await folders.cancel(request)
        do {
            try await client(asking: request).cancel(request)
        } catch .notFound {
            return
        }
    }

    nonisolated func updates(of request: BuildRequestID) -> AsyncStream<BuildUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: BuildUpdate.self)
        let task = Task {
            let sources = [await client(asking: request).updates(of: request), folders.updates(of: request)]
            for await update in Self.merged(sources, endsAfter: { if case .finished = $0 { true } else { false } }) {
                continuation.yield(update)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    nonisolated func pipelineUpdates() -> AsyncStream<PipelineUpdate> {
        Self.merged([pipelines.stream(), folders.pipelineUpdates()])
    }

    func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) {
        try await side(of: chunk.digest, in: request).fetch(chunk, of: request, to: destination, progress: progress)
    }

    func allowRelay(for request: BuildRequestID) async {
        await client(asking: request).allowRelay(for: request)
    }

    func fetchCover(_ cover: CoverImage, from host: PersonRef, to destination: URL) async throws(Reason) {
        try await client(reaching: host).fetchCover(cover, from: host, to: destination)
    }

    func verify(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async throws(Reason) -> Bool {
        try await side(of: chunk.digest, in: request).verify(chunk, of: request, at: file)
    }

    func reportHeld(_ chunks: HeldChunks, to host: PersonRef) async throws(Reason) {
        try await client(reaching: host).reportHeld(chunks, to: host)
    }

    func removeBuildFolder(_ host: PersonRef) async throws(Reason) {
        try await folders.removeBuildFolder(host)
    }

    nonisolated func changes() -> AsyncStream<BuildClientChange> {
        Self.merged([hub.subscribe(), folders.changes()])
    }

    private func side(asking request: BuildRequestID) async -> Side? {
        for side in [playing] + staying where await side.client.hasAsked(request) { return side }
        return nil
    }

    private func client(asking request: BuildRequestID) async -> BurrowBuildClient {
        await side(asking: request)?.client ?? playing.client
    }

    private func client(reaching host: PersonRef) async -> any BuildServiceClient {
        if await folders.catalog(of: host) != nil { return folders }
        for side in [playing] + staying where await side.client.catalog(of: host) != nil { return side.client }
        return playing.client
    }

    private func side(of chunk: Digest, in request: BuildRequestID) async -> any BuildServiceClient {
        BurrowBuildClient.recognizes(chunk) ? await client(asking: request) : folders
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
