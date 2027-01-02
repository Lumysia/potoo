import Foundation
import GRDB
import PotooInterface
import PotooOutbox

public actor BuildService {
    public nonisolated let layout: HostLayout
    var engines: [HostedEngine]
    let transport: any HostTransport
    let pipelineArchives: Bool
    let library: DatabaseQueue
    let database: DatabaseQueue
    let outbox: OutboxSender<HostMessage>
    let log = Log("host")
    var running: (job: BuildJobID, kind: JobKind, task: Task<Void, Never>)?
    var interrupted: BuildJobID?
    var stopping = false
    var paused: Reason?
    var progress: BuildProgress?
    var cursor = StepCursor()
    var overall = OverallProgress()
    var forecast: BuildForecast?
    var timeLeft = SteadyTimeLeft()
    var foretold: [BuildJobID: Duration?] = [:]
    var foretelling: Task<Void, Never>?
    var lastStatus = ContinuousClock.now - .seconds(10)
    var worker: Task<Void, Never>?
    var isUntidy = false
    /// The game files the last scan found and no engine has read, by path.
    var unread: [String: UnreadFile] = [:]
    /// Files that only share an ending with games, as they were when looked into.
    var others: Set<PackageFile> = []
    /// What the last scan logged, so that the next one says only what is new.
    var scanProblems: Set<String> = []
    /// Signals when an engine changed, which may have made it ready to read files.
    public nonisolated let engineChanges: AsyncStream<Void>
    let engineChanged: AsyncStream<Void>.Continuation
    /// Signals when the host knows more games, which the shops may have art for.
    public nonisolated let shopArtWanted: AsyncStream<Void>
    let wantShopArt: AsyncStream<Void>.Continuation
    public nonisolated let activityChanges: AsyncStream<Void>
    let activityChanged: AsyncStream<Void>.Continuation

    public init(layout: HostLayout, engines: [EngineSetup], transport: any HostTransport, pipelineArchives: Bool = false) throws(Reason) {
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true, reason: "host-root")
        self.layout = layout
        self.engines = engines.map { setup in
            var engine = HostedEngine(setup: setup)
            engine.settle()
            return engine
        }
        self.transport = transport
        self.pipelineArchives = pipelineArchives
        (activityChanges, activityChanged) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        (engineChanges, engineChanged) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        (shopArtWanted, wantShopArt) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.library = try HostLibrary.open(layout)
        self.database = try HostDatabase.open(layout, library: library)
        self.outbox = OutboxSender(HostMessage.table, in: database)
    }

    public func importSource(_ file: URL) async throws(Reason) -> Digest {
        let digest = try layout.sources.add(file.resolvingSymlinksInPath())
        let description = try await describe(digest, named: file.lastPathComponent)
        let row = SourceRow(digest: digest, size: try layout.sources.size(of: digest), name: file.lastPathComponent, description: description)
        try library.writing { db in
            if try SourceRow.fetchOne(db, key: digest.rawValue) == nil { try row.insert(db) }
        }
        try await findShopArt()
        return digest
    }

    public func importCodeMod(_ file: URL) async throws(Reason) -> Digest {
        let digest = try layout.sources.add(file.resolvingSymlinksInPath())
        try database.writing { db in
            if try CodeModRow.fetchOne(db, key: digest.rawValue) == nil { try CodeModRow(digest: digest.rawValue, name: file.lastPathComponent).insert(db) }
        }
        return digest
    }

    public func catalog(settings: [SettingDefinition] = []) async throws(Reason) -> HostCatalog {
        let next = try await nextBuilds()
        let readable = try readableSources()
        let sources = try library.reading { db in try SourceRow.filter(Column("title") != nil).order(Column("title"), Column("version")).fetchAll(db) }.filter { readable.contains($0.digest) }
        let art = try covers()
        let shopArt = try shopArt()
        let shown = try displayVersions()
        let named = try library.reading { db in try Self.storedNames(db) }
        let readers = try library.reading { db in try Self.readers(db) }
        let offers = offers()
        let games = Dictionary(grouping: sources) { $0.title ?? "" }.sorted { $0.key < $1.key }.compactMap { title, rows -> HostGame? in
            guard let base = rows.last(where: { $0.kind == .base }) else { return nil }
            let updates = rows.filter { $0.kind == .update && $0.version ?? 0 > base.version ?? 0 }.compactMap { update -> HostGame.Version? in
                let packages = [base, update] + Self.layers(under: update, over: base, among: rows)
                let engines = engines(building: update.version, from: packages, offers: offers, readers: readers)
                return engines.isEmpty ? nil : HostGame.Version(update: Digest(update.digest), number: update.version ?? 0, display: shown[update.digest], engines: engines)
            }
            let versions = [HostGame.Version(update: nil, number: base.version ?? 0, display: shown[base.digest], engines: engines(building: base.version, from: [base], offers: offers, readers: readers))] + updates
            guard versions.contains(where: { !$0.engines.isEmpty }) else { return nil }
            let name = Self.name(of: base, updates: rows, in: named)
            let dlc = rows.filter { $0.kind == .dlc && !builders(taking: [base, $0], offers: offers, readers: readers).isEmpty }.map { HostGame.Content(digest: Digest($0.digest), name: named[$0.digest] ?? Self.addOnName($0.name, of: Array(name.values.values))) }
            let newest = (rows.filter { $0.kind == .update }.reversed() + [base]).lazy.compactMap { art[$0.digest] }.first { !$0.isEmpty }
            return HostGame(title: TitleID(title), name: name, base: Digest(base.digest), versions: versions, dlc: dlc, covers: newest ?? shopArt[title]?[.cover].map { [Self.shopLanguage: $0] } ?? [:], banner: shopArt[title]?[.banner], next: next[title])
        }
        let waiting = waitingGames(besides: games, among: sources, named: named)
        return HostCatalog(games: games, waiting: waiting.isEmpty ? nil : waiting, engines: offers, settings: settings, published: Date())
    }

    static func name(of base: SourceRow, updates: [SourceRow], in named: [String: LocalizedText]) -> LocalizedText {
        (updates.filter { $0.kind == .update }.reversed() + [base]).lazy.compactMap { named[$0.digest] }.first ?? fileName(base.name)
    }

    static func fileName(_ fileName: String) -> LocalizedText {
        LocalizedText(stringLiteral: fileStem(fileName))
    }

    static func fileStem(_ fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        let untagged = stem.replacingOccurrences(of: #"\[(?:[0-9A-Fa-f]{16}|v?\d+(?:\.\d+)*|[A-Z]{2,3}|UPD[^\]]*)\]"#, with: " ", options: .regularExpression)
        let name = untagged.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name.isEmpty ? stem : name
    }

    static func addOnName(_ fileName: String, of game: [String]) -> LocalizedText {
        let full = fileStem(fileName)
        let keys = Set(game.map(nameKey).filter { !$0.isEmpty })
        var rest = Substring(full)
        while let cut = keys.lazy.compactMap({ Self.dropping($0, from: rest) }).first, !cut.isEmpty {
            rest = cut
        }
        let unwrapped = rest.hasSuffix("]") && !rest.contains("[") || rest.hasSuffix(")") && !rest.contains("(") ? rest.dropLast() : rest
        let name = unwrapped.trimmingCharacters(in: .whitespaces)
        return LocalizedText(stringLiteral: name.isEmpty ? full : name)
    }

    static func nameKey(_ name: some StringProtocol) -> String {
        String(name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    private static func dropping(_ key: String, from name: Substring) -> Substring? {
        var matched = ""
        var end = name.startIndex
        while matched.count < key.count, end < name.endIndex {
            matched += nameKey(String(name[end]))
            end = name.index(after: end)
        }
        guard matched == key, end < name.endIndex, !isNamePart(name[end]) else { return nil }
        return name[end...].drop { !Self.isNamePart($0) }
    }

    private static func isNamePart(_ character: Character) -> Bool {
        !nameKey(String(character)).isEmpty
    }

    public func receive(_ request: BuildRequest, from person: PersonRef) async throws(Reason) {
        let manifestDigest = try BuildKeys.manifestDigest(request.manifest)
        guard try !knows(request.id) else { return }
        if let job = try openJob(for: manifestDigest) {
            try database.writing { db in
                try RequestRow(id: request.id.rawValue, person: person.rawValue, job: job.id, device: try Wire.encode(request.device), receivedAt: Date(), state: .waiting).insert(db)
                try Self.queue(BuildAccepted(request: request.id, job: BuildJobID(job.id)), to: person, in: db)
            }
            await publishStatus(force: true)
        } else if let artifact = try await finishedArtifact(for: request.manifest, manifestDigest: manifestDigest) {
            try database.writing { db in
                try RequestRow(id: request.id.rawValue, person: person.rawValue, job: nil, device: try Wire.encode(request.device), receivedAt: Date(), state: .answered, build: artifact.buildKey.rawValue).insert(db)
                try Self.queue(BuildFinished(request: request.id, result: .built(artifact)), to: person, in: db)
            }
            await planPipelines(for: request.id, person: person, device: request.device, artifact: artifact, manifest: request.manifest)
        } else {
            let job = BuildJobID.random()
            try database.writing { db in
                try JobRow(id: job.rawValue, manifestDigest: manifestDigest.rawValue, manifest: try request.manifest.canonicalBytes(), buildKey: nil, state: .queued, createdAt: Date()).insert(db)
                try RequestRow(id: request.id.rawValue, person: person.rawValue, job: job.rawValue, device: try Wire.encode(request.device), receivedAt: Date(), state: .waiting).insert(db)
                try Self.queue(BuildAccepted(request: request.id, job: job), to: person, in: db)
            }
            if running?.kind == .pipelines { interrupt() }
            await takeUpWork()
        }
        await flush()
    }

    public func knows(_ request: BuildRequestID) throws(Reason) -> Bool {
        try database.reading { db in try RequestRow.exists(db, key: request.rawValue) }
    }

    public func refuse(_ request: BuildRequest, from person: PersonRef, because reason: Reason) async throws(Reason) {
        guard try !knows(request.id) else { return }
        try database.writing { db in
            try RequestRow(id: request.id.rawValue, person: person.rawValue, job: nil, device: try Wire.encode(request.device), receivedAt: Date(), state: .answered).insert(db)
            try Self.queue(BuildFinished(request: request.id, result: .failed(step: "receive", logTail: [], reason: reason)), to: person, in: db)
        }
        await flush()
    }

    public func withdraw(_ request: BuildRequest, from person: PersonRef) throws(Reason) {
        guard try !knows(request.id) else { return }
        try database.writing { db in
            try RequestRow(id: request.id.rawValue, person: person.rawValue, job: nil, device: try Wire.encode(request.device), receivedAt: Date(), state: .cancelled).insert(db)
        }
    }

    public func cancel(_ request: BuildRequestID, from person: PersonRef) async throws(Reason) {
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

    public func waitUntilIdle() async {
        while let worker {
            await worker.value
        }
        await flush()
    }

    public func stop() async {
        stopping = true
        interrupt()
        await waitUntilIdle()
    }

    public func pause(for reason: Reason?) async {
        guard paused != reason else { return }
        paused = reason
        if reason != nil { interrupt() }
        await takeUpWork()
    }

    public func resume() async throws(Reason) {
        try database.writing { db in
            try JobRow.filter(Column("state") == JobState.running.rawValue).updateAll(db, Column("state").set(to: JobState.queued.rawValue))
            for job in try JobRow.filter(Column("state") == JobState.cancelled.rawValue).fetchAll(db) { try Self.answerCancelled(BuildJobID(job.id), in: db) }
        }
        if !pipelineArchives {
            let archives = try database.reading { db in try JobRow.filter(Column("kind") == JobKind.pipelines.rawValue && Column("state") == JobState.queued.rawValue).fetchAll(db) }
            for archive in archives { try await cancel(job: BuildJobID(archive.id)) }
        }
        isUntidy = true
        await takeUpWork()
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

    func openJob(for manifestDigest: Digest) throws(Reason) -> JobRow? {
        try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.build.rawValue && Column("manifestDigest") == manifestDigest.rawValue && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).fetchOne(db)
        }
    }

    func finishedArtifact(for manifest: BuildManifest, manifestDigest: Digest) async throws(Reason) -> ArtifactManifest? {
        let candidates = try database.reading { db in try BuildRow.filter(Column("manifestDigest") == manifestDigest.rawValue).fetchAll(db) }
        guard !candidates.isEmpty else { return nil }
        let key = try BuildKeys.buildKey(manifest: manifestDigest, toolchain: try await builder(for: manifest.engine).toolchain(for: manifest), layers: try layers(of: manifest))
        return try usableArtifact(for: key)
    }

    func usableArtifact(for buildKey: Digest) throws(Reason) -> ArtifactManifest? {
        guard let row = try database.reading({ db in try BuildRow.fetchOne(db, key: buildKey.rawValue) }) else { return nil }
        let artifact = try Wire.decode(ArtifactManifest.self, from: row.artifact)
        guard artifact.chunks.allSatisfy({ transport.recognizes($0.digest) }) else { return nil }
        let wanted = Set(artifact.chunks.map(\.digest.rawValue))
        let rows = try database.reading { db in try ChunkRow.filter(wanted.contains(Column("fileID"))).fetchAll(db) }
        guard rows.count == wanted.count, rows.allSatisfy({ layout.chunks.contains(Digest($0.stored)) }) else { return nil }
        try database.writing { db in try BuildRow.filter(key: buildKey.rawValue).updateAll(db, Column("lastUsedAt").set(to: Date())) }
        return artifact
    }

    public func makeWay(for applications: [URL]) async {
        await pause(for: applications.contains { application in engines.contains { $0.setup.builder.isGame(application) } } ? .hostPlaying : nil)
    }

    func takeUpWork() async {
        startWorker()
        foretell()
        await publishStatus(force: true)
    }

    func startWorker() {
        if paused == nil, worker == nil { worker = Task { await self.drain() } }
    }

    private func interrupt() {
        guard let running else { return }
        interrupted = running.job
        running.task.cancel()
    }

    @discardableResult
    func abandon(_ job: BuildJobID) -> Bool {
        guard let running, running.job == job else { return false }
        interrupted = nil
        log.attempt("abandon") {
            try update(job) { row in
                guard row.state.isOpen else { return }
                row.state = .cancelled
                row.finishedAt = Date()
            }
        }
        running.task.cancel()
        return true
    }

    func requeued(_ job: BuildJobID, after error: any Error) -> Bool {
        guard interrupted == job || ((error as? EngineFailure)?.reason == .cancelled && isOpen(job)) else { return false }
        log.attempt("requeue") { try update(job) { if $0.state.isOpen { $0.state = .queued } } }
        return true
    }

    private func isOpen(_ job: BuildJobID) -> Bool {
        (try? database.reading { db in try JobRow.fetchOne(db, key: job.rawValue) })??.state.isOpen == true
    }

    private func drain() async {
        while !stopping, paused == nil {
            if isUntidy {
                isUntidy = false
                await tidy()
                continue
            }
            guard let job = nextJob() else { break }
            let task = Task { job.kind == .build ? await self.run(job) : await self.runPipelines(job) }
            running = (BuildJobID(job.id), job.kind, task)
            await task.value
            running = nil
            isUntidy = true
            foretold = foretold.filter { $0.value != nil }
            foretell()
            await flush()
            activityChanged.yield()
        }
        worker = nil
    }

    private func nextJob() -> JobRow? {
        log.attempt("next-job") {
            try database.reading { db -> JobRow? in
                for kind in JobKind.allCases {
                    if let row = try JobRow.filter(Column("state") == JobState.queued.rawValue && Column("kind") == kind.rawValue).order(Column("createdAt")).fetchOne(db) { return row }
                }
                return nil
            }
        } ?? nil
    }
}

public struct JobSummary: Sendable {
    public var id: BuildJobID
    public var manifestDigest: Digest
    public var buildKey: Digest?
    public var state: String
    public var clonedFrom: String?
    public var wall: Duration?
    public var cpu: Duration?
    public var peakMemory: Int64?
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
