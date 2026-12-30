import BurrowCore
import Foundation
import PotooBuildClient
import PotooBuildFolder
import PotooInterface

actor BuildClients: BuildServiceClient {
    enum Carrier: Hashable {
        case device
        case player(PlayerID)
    }

    private struct Side {
        let player: PlayerID?
        let client: BurrowBuildClient
        var burrow: Burrow?
        var pipelines: Task<Void, Never>?
    }

    private struct HeardCatalog {
        let catalog: HostCatalog
        let offer: Digest?
    }

    private let onDevice: [any DeviceHost]
    private let asksFriends: Bool
    private let makeClient: @Sendable () -> BurrowBuildClient
    private var playing: Side
    private var staying: [Side] = []
    private var changesFollower: Task<Void, Never>?
    private var heard: [PersonRef: HeardCatalog] = [:]
    private let hub = EventHub<BuildClientChange>()
    private let pipelines = ReplayLog<PipelineUpdate>(supersedes: ==)

    init(onDevice: [any DeviceHost], asksFriends: Bool, burrow makeClient: @escaping @Sendable () -> BurrowBuildClient) {
        self.onDevice = onDevice
        self.asksFriends = asksFriends
        self.makeClient = makeClient
        playing = Side(player: nil, client: makeClient())
    }

    /// One identity must never be open twice.
    func enter(_ player: PlayerID) -> Burrow? {
        if let index = staying.firstIndex(where: { $0.player == player }) {
            playing = staying.remove(at: index)
        } else {
            let client = makeClient()
            playing = Side(player: player, client: client, pipelines: Task { [pipelines] in
                for await update in client.pipelineUpdates() { pipelines.append(update) }
            })
        }
        let client = playing.client
        let changes = client.changes()
        changesFollower?.cancel()
        changesFollower = Task { [weak self] in
            for await change in changes { await self?.pass(change, from: client) }
        }
        return playing.burrow
    }

    private func pass(_ change: BuildClientChange, from client: BurrowBuildClient) async {
        guard case .catalog(let host) = change else {
            hub.send(change)
            return
        }
        guard let catalog = await client.catalog(of: host), heard[host].map({ $0.catalog.published < catalog.published }) ?? true else { return }
        let offer = try? catalog.offer
        let changed = offer == nil || heard[host]?.offer != offer
        heard[host] = HeardCatalog(catalog: catalog, offer: offer)
        if changed { hub.send(change) }
    }

    func connect(_ burrow: Burrow, of player: PlayerID) async -> Bool {
        guard playing.player == player else { return false }
        playing.burrow = burrow
        if asksFriends { await playing.client.connect(burrow) }
        return true
    }

    func leave(stayingOpen: Bool) async {
        let left = playing
        changesFollower?.cancel()
        changesFollower = nil
        playing = Side(player: nil, client: makeClient())
        if stayingOpen { staying.append(left) } else { await close(left) }
    }

    func keepOpen(_ players: Set<PlayerID>) async {
        let ending = staying.filter { side in side.player.map { !players.contains($0) } ?? true }
        staying.removeAll { side in ending.contains { $0.player == side.player } }
        for side in ending { await close(side) }
    }

    var playersStaying: Set<PlayerID> { Set(staying.compactMap(\.player)) }

    private func close(_ side: Side) async {
        side.pipelines?.cancel()
        await side.client.disconnect()
        await side.burrow?.handOver(within: .seconds(3))
        await side.burrow?.close()
    }

    func carriers(of requests: Set<BuildRequestID>) async -> [BuildRequestID: Carrier] {
        var carriers: [BuildRequestID: Carrier] = [:]
        for request in requests {
            if await deviceHost(asked: request) != nil {
                carriers[request] = .device
            } else if let player = await side(asking: request)?.player {
                carriers[request] = .player(player)
            }
        }
        return carriers
    }

    func hosts() async -> [BuildHost] {
        var hosts = await playing.client.hosts()
        for host in onDevice { hosts += await host.hosts() }
        return hosts
    }

    func catalog(of host: PersonRef) async -> HostCatalog? {
        if let here = deviceHost(serving: host) { return await here.catalog(of: host) }
        let current = await playing.client.catalog(of: host)
        guard let earlier = heard[host]?.catalog else { return current }
        return current.map { $0.published < earlier.published ? earlier : $0 } ?? earlier
    }

    func submit(_ request: BuildRequest, to host: PersonRef, attachments: [URL]) async throws(Reason) {
        try await client(reaching: host).submit(request, to: host, attachments: attachments)
    }

    func cancel(_ request: BuildRequestID) async throws(Reason) {
        for host in onDevice { try await host.cancel(request) }
        do {
            try await client(asking: request).cancel(request)
        } catch .notFound {
            return
        }
    }

    nonisolated func updates(of request: BuildRequest, from host: PersonRef) -> AsyncStream<BuildUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: BuildUpdate.self)
        let task = Task {
            let source: any BuildServiceClient = if let here = deviceHost(serving: host) { here } else { await client(asking: request.id) }
            for await update in source.updates(of: request, from: host) {
                continuation.yield(update)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    nonisolated func pipelineUpdates() -> AsyncStream<PipelineUpdate> {
        Self.merged([pipelines.stream()] + onDevice.map { $0.pipelineUpdates() })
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

    func hold(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async {
        await side(of: chunk.digest, in: request).hold(chunk, of: request, at: file)
    }

    func letGo(_ chunks: Set<Digest>) async {
        for side in [playing] + staying { await side.client.letGo(chunks) }
    }

    func reportHeld(_ chunks: HeldChunks, to host: PersonRef) async throws(Reason) {
        try await client(reaching: host).reportHeld(chunks, to: host)
    }

    func removeBuildFolder(_ host: PersonRef) async throws(Reason) {
        guard let here = deviceHost(serving: host) else { throw .unknownHost }
        try await here.removeBuildFolder(host)
    }

    nonisolated func changes() -> AsyncStream<BuildClientChange> {
        Self.merged([hub.subscribe()] + onDevice.map { $0.changes() })
    }

    private func side(asking request: BuildRequestID) async -> Side? {
        for side in [playing] + staying where await side.client.hasAsked(request) { return side }
        return nil
    }

    private func client(asking request: BuildRequestID) async -> BurrowBuildClient {
        await side(asking: request)?.client ?? playing.client
    }

    private func client(reaching host: PersonRef) async throws(Reason) -> any BuildServiceClient {
        if let here = deviceHost(serving: host) { return here }
        guard asksFriends else { throw .noEngineForDevice }
        for side in [playing] + staying where await side.client.catalog(of: host) != nil { return side.client }
        return playing.client
    }

    private func side(of chunk: Digest, in request: BuildRequestID) async -> any BuildServiceClient {
        guard !BurrowBuildClient.recognizes(chunk) else { return await client(asking: request) }
        if let here = await deviceHost(asked: request) ?? onDevice.first { return here }
        return playing.client
    }

    private nonisolated func deviceHost(serving host: PersonRef) -> (any DeviceHost)? { onDevice.first { $0.serves(host) } }

    private func deviceHost(asked request: BuildRequestID) async -> (any DeviceHost)? {
        for host in onDevice where await host.hasAsked(request) { return host }
        return nil
    }

    private static func merged<Element: Sendable>(_ streams: [AsyncStream<Element>]) -> AsyncStream<Element> {
        let (merged, continuation) = AsyncStream.makeStream(of: Element.self)
        let task = Task {
            await withTaskGroup { group in
                for stream in streams {
                    group.addTask {
                        for await element in stream { continuation.yield(element) }
                    }
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return merged
    }
}
