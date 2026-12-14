import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

/// The app's side of build hosts through Burrow. A host is a friend who publishes host status or
/// sent a catalog; requests, cancels and kept-chunk reports go to the host's pair conversation,
/// its answers come back there, and chunks are Burrow files fetched into the app's folders.
/// The conversations are the record: on connect the client reads every friend's conversation,
/// then follows new messages, so a restarted app resumes each request by its id.
public actor BurrowBuildClient: BuildServiceClient {
    struct Connection {
        let burrow: Burrow
        let me: BurrowCore.PersonID
    }

    let roots: [String: URL]
    var connection: Connection?
    var catalogs: [PotooInterface.PersonID: HostCatalog] = [:]
    var statuses: [PotooInterface.PersonID: HostStatus] = [:]
    var names: [PotooInterface.PersonID: String] = [:]
    var hostOf: [BuildRequestID: PotooInterface.PersonID] = [:]
    var logs: [BuildRequestID: ReplayLog<BuildUpdate>] = [:]
    var lastProgress: [BuildRequestID: BuildProgress] = [:]
    var seen: Set<MessageID> = []
    var followers: [Task<Void, Never>] = []
    let pipelineLog = ReplayLog<PipelineUpdate>()
    var relayAllowed: Set<BuildRequestID> = []
    var directOnly: [BuildRequestID: [UUID: any FileFetch]] = [:]
    let captureLog = ReplayLog<CaptureRequest>()
    let hub = EventHub<BuildClientChange>()

    /// `roots` are the Burrow file roots the app registered, by name, so a destination folder
    /// inside one can be named to Burrow.
    public init(roots: [String: URL]) {
        self.roots = roots.mapValues(\.standardizedFileURL)
    }

    /// Starts reading hosts from `burrow`; until then there are none.
    public func connect(_ burrow: Burrow) async {
        guard connection == nil else { return }
        connection = Connection(burrow: burrow, me: burrow.identity.me)
        let events = burrow.events()
        let statuses = burrow.data.entries(of: StatusKind(HostStatus.self))
        followers.append(Task { [weak self] in
            for await event in events {
                guard let self else { return }
                await self.absorb(event)
            }
        })
        followers.append(Task { [weak self] in
            for await entries in statuses {
                guard let self else { return }
                await self.absorb(entries)
            }
        })
        let friends = await MainActor.run { burrow.friends.directory.friends.map(\.id) }
        for friend in friends { await read(friend) }
    }

    public func hosts() async -> [BuildHost] {
        let known = Set(catalogs.keys).union(statuses.keys)
        return known.map { BuildHost(id: $0, name: names[$0] ?? $0.rawValue, status: statuses[$0]) }.sorted { $0.id < $1.id }
    }

    public func catalog(of host: PotooInterface.PersonID) async -> HostCatalog? {
        catalogs[host]
    }

    public func submit(_ request: BuildRequest, to host: PotooInterface.PersonID, attachments: [URL]) async throws(Reason) {
        _ = log(of: request.id)
        hostOf[request.id] = host
        try await send(request, to: host, attachments: attachments.map { AttachmentDraft(source: .copy($0), name: $0.lastPathComponent, mediaType: "application/octet-stream") })
    }

    public func cancel(_ request: BuildRequestID) async throws(Reason) {
        guard let host = hostOf[request] else { throw .notFound }
        try await send(BuildCancel(request: request), to: host)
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
        let burrow = try connected()
        let file = try Self.file(of: chunk)
        let route: FetchRoute = chunk.size >= Self.directOnlyBytes && !relayAllowed.contains(request) ? .directOnly : .any
        let job = burrow.files.fetch(file, to: try location(of: destination), route: route)
        let id = UUID()
        if route == .directOnly { directOnly[request, default: [:]][id] = job }
        defer { directOnly[request]?[id] = nil }
        do {
            try await withTaskCancellationHandler {
                try await Self.follow(job, progress: progress)
            } onCancel: {
                Task { await job.pause() }
            }
        } catch {
            throw Reason(error)
        }
    }

    /// Chunks this big wait for a direct path unless the player lets them through a relay.
    static let directOnlyBytes: Int64 = 32 * 1024 * 1024

    public func allowRelay(for request: BuildRequestID) async {
        relayAllowed.insert(request)
        for job in directOnly[request]?.values ?? [:].values { await job.allowRelay() }
    }

    static func follow(_ job: any FileFetch, progress: @Sendable (TransferProgress) -> Void) async throws(Reason) {
        var waitingSince: Date?
        for await state in job.progress {
            if case .waitingForDirectPath = state.state { waitingSince = waitingSince ?? Date() } else { waitingSince = nil }
            progress(TransferProgress(reused: Int64(state.reusedLocally), downloaded: Int64(state.downloaded), toDownload: Int64(state.total) - Int64(state.reusedLocally), waitingForDirectPathSince: waitingSince))
            switch state.state {
            case .done: return
            case .failed(let error): throw Reason(burrow: error)
            case .running, .paused, .waitingForSource, .waitingForDirectPath: continue
            }
        }
        throw Reason.cancelled
    }

    public func fetchCover(_ cover: CoverImage, from host: PotooInterface.PersonID, to destination: URL) async throws(Reason) {
        let burrow = try connected()
        guard let id = FileID(cover.digest.rawValue), cover.size >= 0 else { throw Reason.malformed.with(["cover": cover.digest.rawValue]) }
        let job = burrow.files.fetch(FileRef(id: id, size: UInt64(cover.size)), to: try location(of: destination))
        try await Self.follow(job) { _ in }
    }

    public func verify(_ chunk: Chunk, at file: URL) async throws(Reason) -> Bool {
        let burrow = try connected()
        let location = try location(of: file)
        do {
            return try await burrow.files.add(.inPlace(location), readers: .ownDevices).id.description == chunk.digest.rawValue
        } catch .notFound {
            return false
        } catch {
            throw Reason(burrow: error)
        }
    }

    public func reportHeld(_ chunks: HeldChunks, to host: PotooInterface.PersonID) async throws(Reason) {
        try await send(chunks, to: host)
    }

    public nonisolated func captureRequests() -> AsyncStream<CaptureRequest> {
        captureLog.stream()
    }

    public func submit(_ result: CaptureResult, files: [URL]) async throws(Reason) {
        guard let host = captureHosts[result.capture] else { throw .notFound }
        try await send(result, to: host, attachments: files.map { AttachmentDraft(source: .copy($0), name: $0.lastPathComponent, mediaType: "application/octet-stream") })
    }

    public nonisolated func changes() -> AsyncStream<BuildClientChange> {
        hub.subscribe()
    }

    var captureHosts: [CaptureID: PotooInterface.PersonID] = [:]
}

extension BurrowBuildClient {
    func connected() throws(Reason) -> Burrow {
        guard let connection else { throw .noOnlineIdentity }
        return connection.burrow
    }

    func send<Kind: PotooInterface.DataKind>(_ message: Kind, to host: PotooInterface.PersonID, attachments: [AttachmentDraft] = []) async throws(Reason) {
        let burrow = try connected()
        guard let friend = BurrowCore.PersonID(host.rawValue) else { throw .unknownHost }
        let content = MessageContent.app(AppPayload(kind: KindName(Kind.descriptor.name), version: Kind.descriptor.version, bytes: try message.encoded()))
        do {
            _ = try await burrow.conversations.send(Draft(content, attachments: attachments), to: .pair(friend))
        } catch {
            throw Reason(burrow: error)
        }
    }

    /// Whether `chunk` is a Burrow file id, the only ids this client fetches.
    public static func recognizes(_ chunk: Digest) -> Bool {
        FileID(chunk.rawValue) != nil
    }

    static func file(of chunk: Chunk) throws(Reason) -> FileRef {
        guard let id = FileID(chunk.digest.rawValue), chunk.size >= 0 else { throw Reason.malformed.with(["chunk": chunk.digest.rawValue]) }
        return FileRef(id: id, size: UInt64(chunk.size))
    }

    func location(of file: URL) throws(Reason) -> FileLocation {
        let path = file.standardizedFileURL.path
        for (name, root) in roots {
            let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
            if path.hasPrefix(prefix) { return FileLocation(root: name, path: String(path.dropFirst(prefix.count))) }
        }
        throw Reason.notFound.with(["file": file.lastPathComponent])
    }

    func log(of request: BuildRequestID) -> ReplayLog<BuildUpdate> {
        if let log = logs[request] { return log }
        let log = ReplayLog<BuildUpdate>(supersedes: { new, old in
            if case .progress = new, case .progress = old { true } else { false }
        })
        logs[request] = log
        return log
    }

    func read(_ friend: BurrowCore.PersonID) async {
        guard let burrow = connection?.burrow else { return }
        for message in await burrow.conversations.open(.pair(friend)).everything() {
            await absorb(message, in: friend)
        }
    }

    func absorb(_ event: BurrowEvent) async {
        switch event {
        case .messageReceived(let message, _, _), .messageChanged(let message):
            guard case .pair(let friend) = message.id.scope else { return }
            await absorb(message, in: friend)
        case .friendAccepted(let friend):
            await read(friend)
        case .friendRemoved(let friend):
            forget(PotooInterface.PersonID(friend.description))
        case .profileChanged(let person):
            let id = PotooInterface.PersonID(person.description)
            guard catalogs[id] != nil || statuses[id] != nil else { return }
            await name(person)
            hub.send(.hosts)
        default:
            break
        }
    }

    func absorb(_ entries: [StatusEntry<HostStatus>]) async {
        var fresh: [PotooInterface.PersonID: HostStatus] = [:]
        for entry in entries.sorted(by: { $0.updated < $1.updated }) {
            fresh[PotooInterface.PersonID(entry.peer.person.description)] = entry.value
        }
        for person in fresh.keys where names[person] == nil {
            if let id = BurrowCore.PersonID(person.rawValue) { await name(id) }
        }
        statuses = fresh
        for status in fresh.values {
            for progress in status.jobs {
                for request in progress.requests where logs[request] != nil && lastProgress[request] != progress {
                    lastProgress[request] = progress
                    log(of: request).append(.progress(progress))
                }
            }
        }
        hub.send(.hosts)
    }

    func absorb(_ message: Message, in friend: BurrowCore.PersonID) async {
        guard case .app(let payload) = message.content, seen.insert(message.id).inserted else { return }
        let host = PotooInterface.PersonID(friend.description)
        let fromHost = message.sender == friend
        do throws(Reason) {
            switch payload.kind.rawValue {
            case BuildRequest.descriptor.name where !fromHost:
                hostOf[try BuildRequest.decoded(from: payload.bytes, version: payload.version).id] = host
            case HostCatalog.descriptor.name where fromHost:
                let catalog = try HostCatalog.decoded(from: payload.bytes, version: payload.version)
                if let known = catalogs[host], known.published > catalog.published { return }
                catalogs[host] = catalog
                if names[host] == nil { await name(friend) }
                hub.send(.catalog(host))
                hub.send(.hosts)
            case BuildAccepted.descriptor.name where fromHost:
                let accepted = try BuildAccepted.decoded(from: payload.bytes, version: payload.version)
                hostOf[accepted.request] = host
                log(of: accepted.request).append(.accepted(accepted))
            case BuildChunkReady.descriptor.name where fromHost:
                let ready = try BuildChunkReady.decoded(from: payload.bytes, version: payload.version)
                log(of: ready.request).append(.chunkReady(ready.chunk))
            case BuildFinished.descriptor.name where fromHost:
                let finished = try BuildFinished.decoded(from: payload.bytes, version: payload.version)
                hostOf[finished.request] = host
                let log = log(of: finished.request)
                log.append(.finished(finished.result))
                log.finish()
            case PipelineReady.descriptor.name where fromHost:
                let ready = try PipelineReady.decoded(from: payload.bytes, version: payload.version)
                pipelineLog.append(.ready(request: ready.request, chunk: ready.chunk))
            case PipelineFailed.descriptor.name where fromHost:
                let failed = try PipelineFailed.decoded(from: payload.bytes, version: payload.version)
                pipelineLog.append(.failed(request: failed.request, reason: failed.reason))
            case CaptureRequest.descriptor.name where fromHost:
                let capture = try CaptureRequest.decoded(from: payload.bytes, version: payload.version)
                captureHosts[capture.id] = host
                captureLog.append(capture)
            default:
                break
            }
        } catch {
            return
        }
    }

    func name(_ person: BurrowCore.PersonID) async {
        guard let burrow = connection?.burrow else { return }
        let name = await MainActor.run { burrow.friends.directory.person(person)?.displayName }
        if let name { names[PotooInterface.PersonID(person.description)] = name }
    }

    func forget(_ host: PotooInterface.PersonID) {
        guard catalogs.removeValue(forKey: host) != nil || statuses.removeValue(forKey: host) != nil else { return }
        hub.send(.hosts)
    }
}
