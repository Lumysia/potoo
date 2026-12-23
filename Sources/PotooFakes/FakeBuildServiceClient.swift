import Foundation
import PotooInterface

/// The build client on one device: build messages and host status through the fake world,
/// chunks from the world's files.
public actor FakeBuildServiceClient: BuildServiceClient {
    private let world: FakeWorld
    private let person: PersonID
    private var hostActors: [PersonID: FakeBuildHost]
    private var logs: [BuildRequestID: ReplayLog<BuildUpdate>] = [:]
    private var seenMessages: Set<String> = []
    private var lastStanding: [BuildRequestID: BuildStanding] = [:]
    private var hostOf: [BuildRequestID: PersonID] = [:]
    private var lastPaused: [BuildRequestID: Reason] = [:]
    private var scanning = false
    private var rescan = false
    private let captureLog = ReplayLog<CaptureRequest>()
    private let pipelineLog = ReplayLog<PipelineUpdate>()
    private var onlyByRelay = false
    private var relayAllowed: Set<BuildRequestID> = []
    private let hub = EventHub<BuildClientChange>()

    public init(world: FakeWorld, person: PersonID, hosts: [FakeBuildHost]) {
        self.world = world
        self.person = person
        self.hostActors = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
        let changes = world.changes()
        Task { [weak self] in
            for await change in changes {
                guard let self else { return }
                await absorb(change)
            }
        }
    }

    public func hosts() async -> [BuildHost] {
        let statuses = await world.statuses(HostStatus.self)
        return hostActors.values.map { host in
            BuildHost(id: host.id, name: host.name, status: statuses.first { $0.person == host.id }?.status, origin: host.origin)
        }.sorted { $0.id < $1.id }
    }

    public func catalog(of host: PersonID) async -> HostCatalog? {
        guard hostActors[host] != nil else { return nil }
        return await world.messages(HostCatalog.self, for: person).last { $0.from == host }?.content
    }

    public func submit(_ request: BuildRequest, to host: PersonID, attachments: [URL]) async throws(Reason) {
        guard let hostActor = hostActors[host] else { throw .unknownHost }
        _ = log(of: request.id)
        hostOf[request.id] = host
        var files: [Digest] = []
        for url in attachments {
            guard let data = FileManager.default.contents(atPath: url.path) else { throw .notFound }
            files.append(await world.put(data))
        }
        try await world.send(request, from: person, to: [host], attachments: files)
        try await hostActor.receive(request, from: person)
        await scan()
    }

    public func cancel(_ request: BuildRequestID) async throws(Reason) {
        for host in hostActors.values {
            try await world.send(BuildCancel(request: request), from: person, to: [host.id])
            await host.cancel(request)
        }
        log(of: request).finish()
    }

    public nonisolated func updates(of request: BuildRequestID) -> AsyncStream<BuildUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: BuildUpdate.self)
        let task = Task {
            for await update in await self.log(of: request).stream() {
                continuation.yield(update)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public nonisolated func pipelineUpdates() -> AsyncStream<PipelineUpdate> {
        pipelineLog.stream()
    }

    public func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) {
        if let existing = FileManager.default.contents(atPath: destination.path), FakeDigest.of(existing) == chunk.digest {
            progress(TransferProgress(reused: chunk.size, toDownload: 0))
            return
        }
        guard let data = await world.file(chunk.digest) else { throw .notFound }
        guard FakeDigest.of(data) == chunk.digest else { throw .damagedFile }
        if onlyByRelay, !relayAllowed.contains(request) {
            progress(TransferProgress(toDownload: chunk.size, waiting: TransferWait(.directPath, since: Date())))
            while onlyByRelay, !relayAllowed.contains(request) {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { throw .cancelled }
            }
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination)
        } catch {
            throw Reason(error)
        }
        progress(TransferProgress(downloaded: chunk.size, toDownload: chunk.size))
    }

    /// Makes hosts reachable only through a relay, so downloads wait until a request is allowed it.
    public func reachHostsOnlyByRelay(_ only: Bool) {
        onlyByRelay = only
    }

    public func allowRelay(for request: BuildRequestID) async {
        relayAllowed.insert(request)
    }

    public func fetchCover(_ cover: CoverImage, from host: PersonID, to destination: URL) async throws(Reason) {
        guard hostActors[host] != nil, let data = await world.file(cover.digest), FakeDigest.of(data) == cover.digest else { throw .notFound }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination)
        } catch {
            throw Reason(error)
        }
    }

    public func verify(_ chunk: Chunk, at file: URL) async throws(Reason) -> Bool {
        FileManager.default.contents(atPath: file.path).map { FakeDigest.of($0) == chunk.digest } ?? false
    }

    public func reportHeld(_ chunks: HeldChunks, to host: PersonID) async throws(Reason) {
        try await world.send(chunks, from: person, to: [host])
    }

    public nonisolated func captureRequests() -> AsyncStream<CaptureRequest> {
        captureLog.stream()
    }

    public func submit(_ result: CaptureResult, files: [URL]) async throws(Reason) {
        guard let host = await world.messages(CaptureRequest.self, for: person).first(where: { $0.content.id == result.capture })?.from else { throw .notFound }
        var attached: [Digest] = []
        for url in files {
            guard let data = FileManager.default.contents(atPath: url.path) else { throw .notFound }
            attached.append(await world.put(data))
        }
        try await world.send(result, from: person, to: [host], attachments: attached)
    }

    public func removeBuildFolder(_ host: PersonID) async throws(Reason) {
        guard case .buildFolder = hostActors[host]?.origin else { throw .unknownHost }
        hostActors[host] = nil
        hub.send(.hosts)
    }

    public nonisolated func changes() -> AsyncStream<BuildClientChange> {
        hub.subscribe()
    }

    private func log(of request: BuildRequestID) -> ReplayLog<BuildUpdate> {
        if let log = logs[request] { return log }
        let log = ReplayLog<BuildUpdate>(supersedes: { new, old in
            switch (new, old) {
            case (.standing, .standing), (.paused, .paused): true
            default: false
            }
        })
        logs[request] = log
        return log
    }

    private func absorb(_ change: FakeWorld.Change) async {
        switch change {
        case .status(kind: HostStatus.descriptor.name):
            hub.send(.hosts)
        case .message(to: person, kind: HostCatalog.descriptor.name):
            for host in hostActors.keys { hub.send(.catalog(host)) }
        default:
            break
        }
        await scan()
    }

    private func scan() async {
        guard !scanning else {
            rescan = true
            return
        }
        scanning = true
        repeat {
            rescan = false
            await scanOnce()
        } while rescan
        scanning = false
    }

    private func scanOnce() async {
        for message in await world.messages(BuildAccepted.self, for: person) where seenMessages.insert(message.id).inserted {
            log(of: message.content.request).append(.accepted(message.content))
        }
        for message in await world.messages(BuildChunkReady.self, for: person) where seenMessages.insert(message.id).inserted {
            log(of: message.content.request).append(.chunkReady(message.content.chunk))
        }
        for status in await world.statuses(HostStatus.self) where hostActors[status.person] != nil {
            for request in logs.keys where hostOf[request] == status.person {
                if lastPaused[request] != status.status.paused {
                    lastPaused[request] = status.status.paused
                    log(of: request).append(.paused(status.status.paused))
                }
                if let standing = status.status.standing(of: request, after: lastStanding[request]), lastStanding[request] != standing {
                    lastStanding[request] = standing
                    log(of: request).append(.standing(standing))
                }
            }
        }
        for message in await world.messages(BuildFinished.self, for: person) where seenMessages.insert(message.id).inserted {
            let log = log(of: message.content.request)
            log.append(.finished(message.content.result))
            log.finish()
        }
        for message in await world.messages(PipelineReady.self, for: person) where seenMessages.insert(message.id).inserted {
            pipelineLog.append(.ready(request: message.content.request, chunk: message.content.chunk))
        }
        for message in await world.messages(PipelineFailed.self, for: person) where seenMessages.insert(message.id).inserted {
            pipelineLog.append(.failed(request: message.content.request, reason: message.content.reason))
        }
        for message in await world.messages(CaptureRequest.self, for: person) where seenMessages.insert(message.id).inserted {
            captureLog.append(message.content)
        }
    }
}
