import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

/// The app's side of build hosts through Burrow. A host is a friend who publishes host status or
/// sent a catalog; requests, cancels and kept-chunk reports go to the host's pair conversation,
/// its answers come back there, and chunks are Burrow files fetched into the app's folders.
/// The conversations are the record: on connect the client reads every friend's conversation,
/// then follows new messages, so a restarted app resumes each request by its id. A friend's
/// answer counts only for a request that was sent to that friend.
public actor BurrowBuildClient: BuildServiceClient {
    struct Connection {
        let burrow: Burrow
        let me: BurrowCore.PersonID
    }

    let roots: [String: URL]
    let cableChanges: @Sendable (URL) -> AsyncStream<Void>
    var connection: Connection?
    var catalogs: [PotooInterface.PersonID: HostCatalog] = [:]
    var arrivingCatalogs: [PotooInterface.PersonID: ArrivingCatalog] = [:]
    var statuses: [PotooInterface.PersonID: HostStatus] = [:]
    var names: [PotooInterface.PersonID: String] = [:]
    var hostOf: [BuildRequestID: PotooInterface.PersonID] = [:]
    var logs: [BuildRequestID: ReplayLog<BuildUpdate>] = [:]
    var lastStanding: [BuildRequestID: BuildStanding] = [:]
    var lastPaused: [BuildRequestID: Reason] = [:]
    var seen: Set<MessageID> = []
    var followers: [Task<Void, Never>] = []
    let pipelineLog = ReplayLog<PipelineUpdate>()
    var relayAllowed: Set<BuildRequestID> = []
    var directOnly: [BuildRequestID: [UUID: any FileFetch]] = [:]
    let hub = EventHub<BuildClientChange>()

    /// `roots` are the Burrow file roots the app registered, by name, so a destination folder
    /// inside one can be named to Burrow.
    /// `cableChanges` wakes a fetch when a cable may have written into its download folder.
    public init(roots: [String: URL], cableChanges: @escaping @Sendable (URL) -> AsyncStream<Void> = CableWatch.changes) {
        self.roots = roots.mapValues(\.standardizedFileURL)
        self.cableChanges = cableChanges
    }

    /// Starts reading hosts from `burrow`; until then there are none.
    public func connect(_ burrow: Burrow) async {
        guard connection == nil else { return }
        connection = Connection(burrow: burrow, me: burrow.identity.me)
        for waiter in awaitingConnection.values { waiter.resume(returning: burrow) }
        awaitingConnection = [:]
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
        followers.append(Task { [weak self] in
            for await names in await Self.names(in: burrow) {
                guard let self else { return }
                await self.rename(to: names)
            }
        })
        let friends = await MainActor.run { burrow.friends.directory.friends.map(\.id) }
        for friend in friends { await read(friend) }
    }

    public func disconnect() {
        followers.forEach { $0.cancel() }
        followers = []
        arrivingCatalogs.values.forEach { $0.task.cancel() }
        arrivingCatalogs = [:]
        connection = nil
    }

    var known: Set<PotooInterface.PersonID> { Set(catalogs.keys).union(statuses.keys) }

    public func hosts() async -> [BuildHost] {
        known.map { BuildHost(id: $0, name: names[$0] ?? $0.rawValue, status: statuses[$0]) }.sorted { $0.id < $1.id }
    }

    public func catalog(of host: PotooInterface.PersonID) async -> HostCatalog? {
        catalogs[host]
    }

    /// Calls made before `connect` wait for it, since the app starts its modules before Burrow opens.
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
        let burrow = try await connected()
        let file = try Self.file(of: chunk)
        let route: FetchRoute = chunk.size >= Self.directOnlyBytes && !relayAllowed.contains(request) ? .directOnly : .any
        let job = burrow.files.fetch(file, to: try location(of: destination), route: route)
        let id = UUID()
        if route == .directOnly { directOnly[request, default: [:]][id] = job }
        defer { directOnly[request]?[id] = nil }
        let transfer = "request=\(request.rawValue) chunk=\(chunk.digest.rawValue)"
        let started = ContinuousClock.now
        transferLog.note("\(transfer) phase=started bytes=\(chunk.size) route=\(route == .directOnly ? "direct-only" : "any")")
        let share = CableShare(TransferProgress(toDownload: chunk.size))
        let folder = destination.deletingLastPathComponent()
        let files = CableFill.files(in: folder)
        let cable = CableFill(job: job, files: files, locations: (try location(of: files.part), try location(of: files.whole)), share: share, note: { [transferLog] in transferLog.note("\(transfer) phase=\($0)") }, report: progress)
        let changes = cableChanges(folder)
        let watching = Task { await cable.run(changes) }
        defer { watching.cancel() }
        do {
            let (moved, meter) = try await withTaskCancellationHandler {
                try await Self.follow(job, log: transferLog, as: transfer) { shown in
                    if share.fromSources(shown) { progress(shown) }
                }
            } onCancel: {
                Task { await job.pause() }
            }
            transferLog.note("\(transfer) phase=done reused=\(moved.reused) downloaded=\(moved.downloaded) \(meter.logged) ms=\((ContinuousClock.now - started).milliseconds)")
        } catch {
            let reason = Reason(error)
            transferLog.problem("\(transfer) phase=\(reason.code == Reason.cancelled.code ? "paused" : "failed") reason=\(reason.logged) ms=\((ContinuousClock.now - started).milliseconds)")
            throw reason
        }
    }

    /// Chunks this big wait for a direct path unless the player lets them through a relay.
    static let directOnlyBytes: Int64 = 32 * 1024 * 1024

    public func allowRelay(for request: BuildRequestID) async {
        relayAllowed.insert(request)
        for job in directOnly[request]?.values ?? [:].values { await job.allowRelay() }
    }

    /// Passes on a fetch's progress until it ends, saying what it waits for, and returns its last
    /// progress and how fast its sources were.
    static func follow(_ job: any FileFetch, log: Log? = nil, as transfer: String = "", progress: @Sendable (TransferProgress) -> Void) async throws(Reason) -> (last: TransferProgress, meter: TransferMeter) {
        var last = TransferProgress(toDownload: Int64(job.file.size))
        var meter = TransferMeter()
        for await state in job.progress {
            meter.saw(state, at: .now)
            let kind = waitKind(of: state.state)
            let waiting = last.waiting?.continued(as: kind, at: Date()) ?? kind.map { TransferWait($0, since: Date()) }
            if waiting?.kind != last.waiting?.kind {
                log?.note("\(transfer) phase=\(waiting.map { "waiting-for-\($0.kind.rawValue)" } ?? "moving") downloaded=\(state.downloaded)")
            }
            last = TransferProgress(reused: Int64(state.reusedLocally), downloaded: Int64(state.downloaded), toDownload: Int64(state.total) - Int64(state.reusedLocally), waiting: waiting, heldFromStart: Int64(state.heldFromStart))
            progress(last)
            switch state.state {
            case .done: return (last, meter)
            case .failed(let error): throw Reason(burrow: error)
            case .running, .paused, .waitingForSource, .waitingForDirectPath: continue
            }
        }
        throw Reason.cancelled
    }

    static func waitKind(of state: FileProgress.State) -> TransferWait.Kind? {
        switch state {
        case .waitingForSource: .source
        case .waitingForDirectPath: .directPath
        case .running, .paused, .done, .failed: nil
        }
    }

    public func fetchCover(_ cover: CoverImage, from host: PotooInterface.PersonID, to destination: URL) async throws(Reason) {
        let burrow = try await connected()
        guard let id = FileID(cover.digest.rawValue), cover.size >= 0 else { throw Reason.malformed.with(["cover": cover.digest.rawValue]) }
        let job = burrow.files.fetch(FileRef(id: id, size: UInt64(cover.size)), to: try location(of: destination))
        _ = try await Self.follow(job) { _ in }
    }

    public func verify(_ chunk: Chunk, at file: URL) async throws(Reason) -> Bool {
        let burrow = try await connected()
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

    public func removeBuildFolder(_ host: PotooInterface.PersonID) async throws(Reason) {
        throw .unknownHost
    }

    public nonisolated func changes() -> AsyncStream<BuildClientChange> {
        hub.subscribe()
    }

    var awaitingConnection: [UUID: CheckedContinuation<Burrow, any Error>] = [:]
    let transferLog = Log("transfer")
}

extension BurrowBuildClient {
    func connected() async throws(Reason) -> Burrow {
        if let connection { return connection.burrow }
        let id = UUID()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        awaitingConnection[id] = continuation
                    }
                }
            } onCancel: {
                Task { await self.stopAwaiting(id) }
            }
        } catch {
            throw .cancelled
        }
    }

    func stopAwaiting(_ id: UUID) {
        awaitingConnection.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    func send<Kind: PotooInterface.DataKind>(_ message: Kind, to host: PotooInterface.PersonID, attachments: [AttachmentDraft] = []) async throws(Reason) {
        let burrow = try await connected()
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
            switch (new, old) {
            case (.standing, .standing), (.paused, .paused): true
            default: false
            }
        })
        logs[request] = log
        return log
    }

    func read(_ friend: BurrowCore.PersonID) async {
        guard let burrow = connection?.burrow else { return }
        do {
            let catalog = try await burrow.conversations.messages(of: [Self.kind(HostCatalog.self)], in: .pair(friend), newest: 1)
            let longCatalog = try await burrow.conversations.messages(of: [Self.kind(LongHostCatalog.self)], in: .pair(friend), newest: 1)
            let talk = try await burrow.conversations.messages(of: Self.requestKinds, in: .pair(friend))
            let asked = talk.filter { $0.sender != friend }, answered = talk.filter { $0.sender == friend }
            for message in catalog + longCatalog + asked + answered { await absorb(message, in: friend) }
        } catch {
            transferLog.problem("phase=read-host-messages reason=\(Reason(burrow: error).logged)")
        }
    }

    static let requestKinds: Set<KindName> = [kind(BuildRequest.self), kind(BuildAccepted.self), kind(BuildFinished.self), kind(PipelineReady.self), kind(PipelineFailed.self)]

    static func kind(_ kind: any PotooInterface.DataKind.Type) -> KindName {
        KindName(kind.descriptor.name)
    }

    func absorb(_ event: BurrowEvent) async {
        switch event {
        case .appMessageReceived(let message, _):
            guard case .pair(let friend) = message.id.scope else { return }
            let asked = hostOf.count
            await absorb(message, in: friend)
            if message.sender != friend, hostOf.count > asked { await read(friend) }
        case .friendAccepted(let friend):
            await read(friend)
        case .friendRemoved(let friend):
            forget(PotooInterface.PersonID(friend.description))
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
        let known = known
        statuses = fresh
        for request in logs.keys { tellStatus(request) }
        if known != self.known { hub.send(.hosts) }
        hub.send(.status)
    }

    /// Adds to a request's updates why its host holds it back and where it stands there, when
    /// that changed.
    func tellStatus(_ request: BuildRequestID) {
        guard let host = hostOf[request] else { return }
        let reason = statuses[host]?.paused
        if lastPaused[request] != reason {
            lastPaused[request] = reason
            log(of: request).append(.paused(reason))
        }
        if let standing = statuses[host]?.standing(of: request, after: lastStanding[request]), lastStanding[request] != standing {
            lastStanding[request] = standing
            log(of: request).append(.standing(standing))
        }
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
                await take(try HostCatalog.decoded(from: payload.bytes, version: payload.version), from: friend)
            case LongHostCatalog.descriptor.name where fromHost:
                fetch(try LongHostCatalog.decoded(from: payload.bytes, version: payload.version), in: message.attachments.first?.file, from: friend)
            case BuildAccepted.descriptor.name where fromHost:
                let accepted = try BuildAccepted.decoded(from: payload.bytes, version: payload.version)
                guard answers(accepted.request, from: host, in: message.id) else { return }
                log(of: accepted.request).append(.accepted(accepted))
                tellStatus(accepted.request)
            case BuildFinished.descriptor.name where fromHost:
                let finished = try BuildFinished.decoded(from: payload.bytes, version: payload.version)
                guard answers(finished.request, from: host, in: message.id) else { return }
                let log = log(of: finished.request)
                log.append(.finished(finished.result))
                log.finish()
            case PipelineReady.descriptor.name where fromHost:
                let ready = try PipelineReady.decoded(from: payload.bytes, version: payload.version)
                guard answers(ready.request, from: host, in: message.id) else { return }
                pipelineLog.append(.ready(request: ready.request, chunk: ready.chunk))
            case PipelineFailed.descriptor.name where fromHost:
                let failed = try PipelineFailed.decoded(from: payload.bytes, version: payload.version)
                guard answers(failed.request, from: host, in: message.id) else { return }
                pipelineLog.append(.failed(request: failed.request, reason: failed.reason))
            default:
                break
            }
        } catch {
            transferLog.problem("phase=read-host-message kind=\(payload.kind.rawValue) version=\(payload.version) reason=\(error.logged)")
            if fromHost, error.code == Reason.needsNewerApp.code { end(payload, from: host, in: message.id, because: error) }
        }
    }

    /// Ends the request a newer host's last word is about, which this app can't read, so nothing
    /// waits for it forever.
    func end(_ payload: AppPayload, from host: PotooInterface.PersonID, in message: MessageID, because reason: Reason) {
        guard let request = try? Wire.decode(AnsweredRequest.self, from: payload.bytes).request, answers(request, from: host, in: message) else { return }
        switch payload.kind.rawValue {
        case BuildFinished.descriptor.name:
            let log = log(of: request)
            log.append(.finished(.failed(step: "receive", logTail: [], reason: reason)))
            log.finish()
        case PipelineReady.descriptor.name, PipelineFailed.descriptor.name:
            pipelineLog.append(.failed(request: request, reason: reason))
        default:
            break
        }
    }

    /// What every answer of a host has, whatever its version.
    private struct AnsweredRequest: Decodable {
        var request: BuildRequestID
    }

    /// Whether `host` was asked for this request. An answer ahead of the request it belongs to
    /// (another of the player's devices asked) stays unread until that request turns up.
    func answers(_ request: BuildRequestID, from host: PotooInterface.PersonID, in message: MessageID) -> Bool {
        guard let asked = hostOf[request] else {
            seen.remove(message)
            return false
        }
        return asked == host
    }

    func name(_ person: BurrowCore.PersonID) async {
        guard let burrow = connection?.burrow else { return }
        let name = await MainActor.run { burrow.friends.directory.person(person)?.displayName }
        if let name { names[PotooInterface.PersonID(person.description)] = name }
    }

    /// Follows the names the directory gives people, which change when the person renames a host.
    @MainActor
    static func names(in burrow: Burrow) -> Observations<[BurrowCore.PersonID: String], Never> {
        Observations { burrow.friends.directory.people.mapValues(\.displayName) }
    }

    func rename(to people: [BurrowCore.PersonID: String]) {
        var changed = false
        for host in known {
            guard let id = BurrowCore.PersonID(host.rawValue), let name = people[id], names[host] != name else { continue }
            names[host] = name
            changed = true
        }
        if changed { hub.send(.hosts) }
    }

    func forget(_ host: PotooInterface.PersonID) {
        arrivingCatalogs.removeValue(forKey: host)?.task.cancel()
        let catalog = catalogs.removeValue(forKey: host)
        let status = statuses.removeValue(forKey: host)
        guard catalog != nil || status != nil else { return }
        hub.send(.hosts)
    }
}
