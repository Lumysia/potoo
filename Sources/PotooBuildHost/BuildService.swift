import Foundation
import GRDB
import PotooInterface

/// A build host: takes build requests, merges equal ones, answers what it built before at once,
/// and runs the rest one at a time through its engine, each in a clone of the nearest earlier
/// build folder. Every request, job, step and outgoing message is written to its database first.
public actor BuildService {
    public nonisolated let layout: HostLayout
    let engine: any EngineBuilder
    let transport: any HostTransport
    let offer: HostOffer
    let pipelineArchives: Bool
    let database: DatabaseQueue
    var running: (job: BuildJobID, kind: JobKind, task: Task<Void, Never>)?
    var interrupted: BuildJobID?
    var stopping = false
    /// What the host's work waits for; nil while it may work.
    var paused: Reason?
    var readyChunks: [BuildJobID: [Chunk]] = [:]
    var progress: BuildProgress?
    var cursor = StepCursor()
    var overall = OverallProgress()
    var lastStatus = ContinuousClock.now - .seconds(10)
    var worker: Task<Void, Never>?
    /// One element whenever the host's jobs or stored builds may have changed.
    public nonisolated let activityChanges: AsyncStream<Void>
    let activityChanged: AsyncStream<Void>.Continuation

    /// `pipelineArchives` is the host owner's choice to compile pipeline archives for the devices it
    /// builds for; off, a device that asks gets none and no archive job runs, and the games play
    /// without one.
    public init(layout: HostLayout, engine: any EngineBuilder, transport: any HostTransport, offer: HostOffer, pipelineArchives: Bool = false) throws(Reason) {
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true, reason: "host-root")
        self.layout = layout
        self.engine = engine
        self.transport = transport
        self.offer = offer
        self.pipelineArchives = pipelineArchives
        (activityChanges, activityChanged) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.database = try HostDatabase.open(at: layout.database)
    }

    /// Adds a game file to the host, frozen as it is now. Returns its digest, the source's identity everywhere.
    public func importSource(_ file: URL) async throws(Reason) -> Digest {
        let digest = try layout.sources.add(file.resolvingSymlinksInPath())
        let description = try await describe([digest]).first ?? nil
        let row = SourceRow(digest: digest.rawValue, size: try layout.sources.size(of: digest), name: file.lastPathComponent, importedAt: Date(), title: description?.title.rawValue, kind: description?.kind, version: description?.version)
        try database.writing { db in
            if try SourceRow.fetchOne(db, key: digest.rawValue) == nil { try row.insert(db) }
        }
        try await findBanners()
        return digest
    }

    /// What this host can build now, as the catalog message every allowed person gets: the games
    /// whose files it can read, so a game on a drive that isn't connected is left out until it is.
    public func catalog(settings: [SettingDefinition] = []) async throws(Reason) -> HostCatalog {
        let next = try await nextBuilds()
        let readable = try readableSources()
        let sources = try database.reading { db in try SourceRow.filter(Column("title") != nil).order(Column("title"), Column("version")).fetchAll(db) }.filter { readable.contains($0.digest) }
        let art = try covers()
        let banners = try banners()
        let shown = try displayVersions()
        let named = try database.reading { db in try Self.storedNames(db) }
        let games = Dictionary(grouping: sources) { $0.title ?? "" }.sorted { $0.key < $1.key }.compactMap { title, rows -> HostGame? in
            guard let base = rows.last(where: { $0.kind == .base }) else { return nil }
            let updates = rows.filter { $0.kind == .update }.map { HostGame.Version(update: Digest($0.digest), number: $0.version ?? 0, display: shown[$0.digest]) }
            let dlc = rows.filter { $0.kind == .dlc }.map { HostGame.Content(digest: Digest($0.digest), name: named[$0.digest] ?? Self.fileName($0.name)) }
            let newest = (rows.filter { $0.kind == .update }.reversed() + [base]).lazy.compactMap { art[$0.digest] }.first { !$0.isEmpty }
            return HostGame(title: TitleID(title), name: Self.name(of: base, updates: rows, in: named), base: Digest(base.digest), versions: [HostGame.Version(update: nil, number: base.version ?? 0, display: shown[base.digest])] + updates, dlc: dlc, covers: newest ?? [:], banner: banners[title], next: next[title])
        }
        return HostCatalog(games: games, engine: offer.engine, engineCommit: offer.engineCommit, targets: offer.targets, settings: settings, published: Date())
    }

    /// The newest update's own name, else the base game's, else what the base's file name says.
    static func name(of base: SourceRow, updates: [SourceRow], in named: [String: LocalizedText]) -> LocalizedText {
        (updates.filter { $0.kind == .update }.reversed() + [base]).lazy.compactMap { named[$0.digest] }.first ?? fileName(base.name)
    }

    /// For a package without readable control data: its file name without the extension and the
    /// bracketed tags dump tools add (title id, version, region, update label); other bracketed
    /// words, like a DLC's name, stay.
    static func fileName(_ fileName: String) -> LocalizedText {
        let stem = (fileName as NSString).deletingPathExtension
        let untagged = stem.replacingOccurrences(of: #"\[(?:[0-9A-Fa-f]{16}|v?\d+(?:\.\d+)*|[A-Z]{2,3}|UPD[^\]]*)\]"#, with: " ", options: .regularExpression)
        let name = untagged.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return LocalizedText(stringLiteral: name.isEmpty ? stem : name)
    }

    public func receive(_ request: BuildRequest, from person: PersonID) async throws(Reason) {
        let manifestDigest = try BuildKeys.manifestDigest(request.manifest)
        let known = try database.reading { db in try RequestRow.fetchOne(db, key: request.id.rawValue) }
        guard known == nil else { return }
        if let job = try openJob(for: manifestDigest) {
            try database.writing { db in
                try RequestRow(id: request.id.rawValue, person: person.rawValue, job: job.id, device: try Wire.encode(request.device), receivedAt: Date(), state: .waiting).insert(db)
                try Self.queue(BuildAccepted(request: request.id, job: BuildJobID(job.id), steps: plannedSteps(for: request.manifest), joinedRunningJob: true), to: person, in: db)
                for chunk in readyChunks[BuildJobID(job.id)] ?? [] {
                    try Self.queue(BuildChunkReady(request: request.id, chunk: chunk), to: person, in: db)
                }
            }
            await publishStatus(force: true)
        } else if let artifact = try await finishedArtifact(for: request.manifest, manifestDigest: manifestDigest) {
            try database.writing { db in
                try RequestRow(id: request.id.rawValue, person: person.rawValue, job: nil, device: try Wire.encode(request.device), receivedAt: Date(), state: .answered).insert(db)
                try Self.queue(BuildFinished(request: request.id, result: .built(artifact)), to: person, in: db)
            }
            await planPipelines(for: request.id, person: person, device: request.device, artifact: artifact, manifest: request.manifest)
        } else {
            let job = BuildJobID.random()
            try database.writing { db in
                try JobRow(id: job.rawValue, manifestDigest: manifestDigest.rawValue, manifest: try request.manifest.canonicalBytes(), buildKey: nil, state: .queued, createdAt: Date()).insert(db)
                try RequestRow(id: request.id.rawValue, person: person.rawValue, job: job.rawValue, device: try Wire.encode(request.device), receivedAt: Date(), state: .waiting).insert(db)
                try Self.queue(BuildAccepted(request: request.id, job: job, steps: plannedSteps(for: request.manifest)), to: person, in: db)
            }
            if running?.kind == .pipelines { interrupt() }
            await takeUpWork()
        }
        await flush()
    }

    /// Withdraws a request; its job stops only when nobody else waits for it.
    public func cancel(_ request: BuildRequestID, from person: PersonID) async throws(Reason) {
        let stopped: String? = try database.writing { db in
            guard var row = try RequestRow.fetchOne(db, key: request.rawValue), row.person == person.rawValue, row.state == .waiting else { return nil }
            row.state = .cancelled
            try row.update(db)
            guard let jobID = row.job else { return nil }
            let others = try RequestRow.filter(Column("job") == jobID && Column("state") == RequestState.waiting.rawValue).fetchCount(db)
            guard others == 0, var job = try JobRow.fetchOne(db, key: jobID), job.state.isOpen else { return nil }
            if job.state == .queued {
                job.state = .cancelled
                job.finishedAt = Date()
                try job.update(db)
            }
            return jobID
        }
        if let stopped { abandon(BuildJobID(stopped)) }
        await publishStatus(force: true)
    }

    /// Waits until every queued job has run.
    public func waitUntilIdle() async {
        while let worker {
            await worker.value
        }
        await flush()
    }

    /// Stops the running job so that it runs again on the next start, and takes no new one.
    public func stop() async {
        stopping = true
        interrupt()
        await waitUntilIdle()
    }

    /// Leaves the machine to something more important for as long as `reason` holds: the running
    /// job ends as in `stop()` and is queued again, and no job runs until this is called with nil.
    /// Requests are still taken, and answered at once when the host has what they ask for.
    public func pause(for reason: Reason?) async {
        guard paused != reason else { return }
        paused = reason
        if reason != nil { interrupt() }
        await takeUpWork()
    }

    /// Restarts jobs a stopped host left open: they run again from their manifests, and the
    /// engine's own keys reuse what the interrupted run finished. Archive jobs an earlier run
    /// queued are cancelled when this run makes none, so every queued job is one this host runs.
    public func resume() async throws(Reason) {
        try database.writing { db in
            try JobRow.filter(Column("state") == JobState.running.rawValue).updateAll(db, Column("state").set(to: JobState.queued.rawValue))
        }
        if !pipelineArchives {
            let archives = try database.reading { db in try JobRow.filter(Column("kind") == JobKind.pipelines.rawValue && Column("state") == JobState.queued.rawValue).fetchAll(db) }
            for archive in archives { try await cancel(job: BuildJobID(archive.id)) }
        }
        await takeUpWork()
    }

    /// Hands every queued message to the transport, oldest first for each person; when one
    /// fails, that person's later messages wait with it and everyone else's still go.
    public func flush() async {
        guard let pending = try? database.reading({ db in try OutboxRow.filter(Column("handedOver") == false).order(Column("createdAt"), Column("id")).fetchAll(db) }) else { return }
        var waiting: Set<String> = []
        for row in pending where !waiting.contains(row.person) {
            do {
                try await transport.deliver(id: row.id, kind: row.kind, payload: row.payload, files: try files(named: row), to: PersonID(row.person))
                try database.writing { db in try OutboxRow.filter(key: row.id).updateAll(db, Column("handedOver").set(to: true)) }
            } catch {
                waiting.insert(row.person)
            }
        }
    }

    func files(named row: OutboxRow) throws(Reason) -> [URL] {
        guard let kind = DataKinds.kind(named: row.kind) as? any FileCarrying.Type else { return [] }
        var urls: [URL] = []
        for file in try kind.decoded(from: row.payload, version: kind.descriptor.version).files {
            if let url = try storedFile(of: file) { urls.append(url) }
        }
        return urls
    }

    public func steps(of job: BuildJobID) throws(Reason) -> [StepOutcome] {
        try database.reading { db in
            try StepRow.filter(Column("job") == job.rawValue).order(Column("idx")).fetchAll(db).map {
                StepOutcome(name: $0.name, ok: $0.ok, warning: $0.warning, summary: $0.summary, elapsed: .milliseconds(Int64($0.elapsedSeconds * 1000)), reused: $0.reused)
            }
        }
    }

    public func jobs() throws(Reason) -> [JobSummary] {
        try database.reading { db in
            try JobRow.order(Column("createdAt")).fetchAll(db).map { JobSummary($0) }
        }
    }

    func plannedSteps(for manifest: BuildManifest) -> [BuildStep] {
        engine.plannedSteps(for: manifest).map { BuildStep(name: $0, reused: false) }
    }

    func openJob(for manifestDigest: Digest) throws(Reason) -> JobRow? {
        try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.build.rawValue && Column("manifestDigest") == manifestDigest.rawValue && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).fetchOne(db)
        }
    }

    func finishedArtifact(for manifest: BuildManifest, manifestDigest: Digest) async throws(Reason) -> ArtifactManifest? {
        let candidates = try database.reading { db in try BuildRow.filter(Column("manifestDigest") == manifestDigest.rawValue).fetchAll(db) }
        guard !candidates.isEmpty else { return nil }
        let key = try BuildKeys.buildKey(manifest: manifestDigest, toolchain: try await engine.toolchain(for: manifest))
        return try usableArtifact(for: key)
    }

    func usableArtifact(for buildKey: Digest) throws(Reason) -> ArtifactManifest? {
        guard let row = try database.reading({ db in try BuildRow.fetchOne(db, key: buildKey.rawValue) }) else { return nil }
        let artifact = try Wire.decode(ArtifactManifest.self, from: row.artifact)
        guard artifact.chunks.allSatisfy({ transport.recognizes($0.digest) }) else { return nil }
        let wanted = Set(artifact.chunks.map(\.digest.rawValue))
        let rows = try database.reading { db in try ChunkRow.filter(wanted.contains(Column("fileID"))).fetchAll(db) }
        guard rows.count == wanted.count, rows.allSatisfy({ layout.chunks.contains(Digest($0.stored)) }) else { return nil }
        if let expires = artifact.signatureExpires, expires < Date() { return nil }
        try database.writing { db in try BuildRow.filter(key: buildKey.rawValue).updateAll(db, Column("lastUsedAt").set(to: Date())) }
        return artifact
    }

    static func queue<Kind: DataKind>(_ message: Kind, to person: PersonID, in db: Database) throws {
        try OutboxRow(id: UUID().uuidString.lowercased(), person: person.rawValue, kind: Kind.descriptor.name, payload: try message.encoded(), createdAt: Date(), handedOver: false).insert(db)
    }

    /// Pauses while one of `applications`, the apps open on this machine, is a game.
    public func makeWay(for applications: [URL]) async {
        await pause(for: applications.contains(where: engine.isGame) ? .hostPlaying : nil)
    }

    /// Runs the queued jobs unless the host is paused, and tells whoever waits for them where they stand.
    func takeUpWork() async {
        if paused == nil, worker == nil { worker = Task { await self.drain() } }
        await publishStatus(force: true)
    }

    /// Ends the running job so that it runs again later, going on from its folder.
    private func interrupt() {
        guard let running else { return }
        interrupted = running.job
        running.task.cancel()
    }

    /// Ends `job` for good if it is the running one.
    @discardableResult
    func abandon(_ job: BuildJobID) -> Bool {
        guard let running, running.job == job else { return false }
        interrupted = nil
        running.task.cancel()
        return true
    }

    /// Puts `job` back in the queue when it ended because it was interrupted.
    func requeued(_ job: BuildJobID) -> Bool {
        guard interrupted == job else { return false }
        try? update(job) { if $0.state.isOpen { $0.state = .queued } }
        return true
    }

    private func drain() async {
        while !stopping, paused == nil, let job = try? database.reading({ db -> JobRow? in
            for kind in JobKind.allCases {
                if let row = try JobRow.filter(Column("state") == JobState.queued.rawValue && Column("kind") == kind.rawValue).order(Column("createdAt")).fetchOne(db) { return row }
            }
            return nil
        }) {
            let task = Task { job.kind == .build ? await self.run(job) : await self.runPipelines(job) }
            running = (BuildJobID(job.id), job.kind, task)
            await task.value
            running = nil
            await flush()
            activityChanged.yield()
        }
        worker = nil
    }
}

/// One job as the host's log keeps it.
public struct JobSummary: Sendable {
    public var id: BuildJobID
    public var manifestDigest: Digest
    public var buildKey: Digest?
    public var state: String
    public var clonedFrom: String?
    public var wall: Duration?
    public var cpu: Duration?
    public var peakMemory: Int64?
    /// Where a failed job stopped and the last lines the engine printed, so a failure needs no other log.
    public var failure: (step: String, logTail: [String], reason: Reason)?

    init(_ row: JobRow) {
        id = BuildJobID(row.id)
        manifestDigest = Digest(row.manifestDigest)
        buildKey = row.buildKey.map { Digest($0) }
        state = row.state.rawValue
        clonedFrom = row.clonedFrom
        wall = row.wallSeconds.map { .milliseconds(Int64($0 * 1000)) }
        cpu = row.cpuSeconds.map { .milliseconds(Int64($0 * 1000)) }
        peakMemory = row.peakMemory
        if let data = row.failure, case .failed(let step, let logTail, let reason)? = try? Wire.decode(BuildFinished.Result.self, from: data) {
            failure = (step, logTail, reason)
        }
    }
}
