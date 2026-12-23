import Foundation
import GRDB
import PotooInterface

extension BuildService {
    func run(_ row: JobRow) async {
        let job = BuildJobID(row.id)
        let started = ContinuousClock.now
        let usageBefore = ChildUsage.now()
        do {
            let manifest = try Wire.decode(BuildManifest.self, from: row.manifest)
            let toolchain = try await timed("read the toolchain", job: job) { () async throws(Reason) in try await engine.toolchain(for: manifest) }
            let key = try BuildKeys.buildKey(manifest: Digest(row.manifestDigest), toolchain: toolchain)
            try update(job) { $0.state = .running; $0.startedAt = Date(); $0.buildKey = key.rawValue }
            let artifact: ArtifactManifest
            if let built = try usableArtifact(for: key) {
                artifact = built
            } else {
                let staged = try await timed("stage the sources and the build folder", job: job, summary: { "host: started from \($0.startedFrom)" }) { () async throws(Reason) in try prepare(job, manifest: manifest, buildKey: key) }
                let engineJob = staged.job
                let output = try await build(engineJob, job: job) { events async throws(EngineFailure) in
                    try await self.engine.build(engineJob, events: events)
                }
                artifact = try await timed("store the chunks", job: job) { () async throws(Reason) in try await store(output, of: engineJob, job: job) }
            }
            let answered = try conclude(job, state: .built, result: .built(artifact), started: started, usageBefore: usageBefore)
            try FileCloner.remove(layout.job(job))
            for request in answered {
                await planPipelines(for: request.id, person: request.person, device: request.device, artifact: artifact, manifest: manifest)
            }
        } catch where requeued(job) {
        } catch let failure as EngineFailure {
            let state: JobState = failure.reason == .cancelled ? .cancelled : .failed
            try? conclude(job, state: state, result: .failed(step: failure.step, logTail: failure.logTail, reason: failure.reason), started: started, usageBefore: usageBefore)
        } catch {
            let reason = (error as? Reason) ?? Reason(error)
            try? conclude(job, state: .failed, result: .failed(step: "prepare", logTail: [], reason: reason), started: started, usageBefore: usageBefore)
        }
        if interrupted == job { interrupted = nil }
        readyChunks[job] = nil
        progress = nil
        await publishStatus(force: true)
    }

    func stagedInputs(for manifest: BuildManifest) throws(Reason) -> (packages: URL, codeMods: [URL]) {
        try freeze(BuildKeys.sources(of: manifest))
        let names = try database.reading { db in
            try SourceRow.filter(BuildKeys.sources(of: manifest).map(\.rawValue).contains(Column("digest"))).fetchAll(db)
        }
        let extensions = Dictionary(uniqueKeysWithValues: names.map { (Digest($0.digest), URL(filePath: $0.name).pathExtension.lowercased()) })
        let fileNames = Dictionary(uniqueKeysWithValues: names.map { (Digest($0.digest), URL(filePath: $0.name).lastPathComponent) })
        for digest in BuildKeys.sources(of: manifest) where extensions[digest] == nil || !layout.sources.contains(digest) {
            throw Reason.notFound.with(["source": digest.rawValue])
        }
        let staging = Staging(layout: layout)
        var packages = [manifest.base] + manifest.dlc
        if let update = manifest.update { packages.append(update) }
        let packageFolder = try staging.packages(packages, extensions: extensions)
        var codeMods: [URL] = []
        for mod in manifest.codeMods {
            codeMods.append(try staging.codeMod(mod, name: fileNames[mod] ?? ""))
        }
        return (packageFolder, codeMods)
    }

    struct StagedJob {
        var job: EngineJob
        var startedFrom: String
    }

    private func prepare(_ job: BuildJobID, manifest: BuildManifest, buildKey: Digest) throws(Reason) -> StagedJob {
        let (packageFolder, codeMods) = try stagedInputs(for: manifest)
        let folder = layout.job(job)
        let work = folder.appending(path: "work")
        let output = folder.appending(path: "out")
        try FileCloner.remove(output)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "job")
        var startedFrom = "the folder this job already had"
        if !FileManager.default.fileExists(atPath: work.path) {
            let source = try nearestWorkFolder(for: manifest, manifestDigest: try BuildKeys.manifestDigest(manifest), excluding: job)
            if let source {
                try FileCloner.clone(source.folder, to: work)
                if source.ownedByFailedJob { try FileCloner.remove(source.folder) }
            } else {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, reason: "work")
            }
            try update(job) { $0.clonedFrom = source?.name }
            startedFrom = source?.why ?? "an empty folder: no earlier build of this game on this host"
        }
        return StagedJob(job: EngineJob(manifest: manifest, buildKey: buildKey, workFolder: work, outputFolder: output, packageFolder: packageFolder, codeMods: codeMods), startedFrom: startedFrom)
    }

    struct WorkStart {
        var folder: URL
        var name: String
        var ownedByFailedJob: Bool
        var why: String
    }

    /// The folder to start from, so the engine's own keys reuse the most of what an earlier run made:
    /// an earlier attempt at the same manifest, else a failed or cancelled attempt at the same game
    /// files and platform under another engine commit or options (the engine's per-shader cache does
    /// not depend on the commit, and an hour of finished shaders must not be redone), else the
    /// finished build sharing the most sources with it (preferring the same platform, then engine
    /// commit, then the newest).
    private func nearestWorkFolder(for manifest: BuildManifest, manifestDigest: Digest, excluding job: BuildJobID) throws(Reason) -> WorkStart? {
        let failedStates = [JobState.failed.rawValue, JobState.cancelled.rawValue]
        let attempts = try database.reading { db in
            try JobRow.filter(Column("manifestDigest") == manifestDigest.rawValue && Column("id") != job.rawValue && failedStates.contains(Column("state"))).order(Column("createdAt").desc).fetchAll(db)
        }
        for attempt in attempts {
            let folder = layout.job(BuildJobID(attempt.id)).appending(path: "work")
            if FileManager.default.fileExists(atPath: folder.path) {
                return WorkStart(folder: folder, name: "job \(attempt.id)", ownedByFailedJob: true, why: "the earlier attempt at this build (job \(Self.short(attempt.id)))")
            }
        }
        let wanted = BuildKeys.sources(of: manifest)
        let others = try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.build.rawValue && Column("manifestDigest") != manifestDigest.rawValue && Column("id") != job.rawValue && failedStates.contains(Column("state"))).order(Column("createdAt").desc).fetchAll(db)
        }
        for attempt in others {
            guard let earlier = try? Wire.decode(BuildManifest.self, from: attempt.manifest),
                  earlier.title == manifest.title, earlier.engine == manifest.engine, earlier.target.platform == manifest.target.platform, BuildKeys.sources(of: earlier) == wanted else { continue }
            let folder = layout.job(BuildJobID(attempt.id)).appending(path: "work")
            if FileManager.default.fileExists(atPath: folder.path) {
                return WorkStart(folder: folder, name: "job \(attempt.id)", ownedByFailedJob: true, why: "the \(attempt.state) attempt at engine \(earlier.engineCommit) (job \(Self.short(attempt.id))): same game files and platform, so what it finished is reused")
            }
        }
        let builds = try database.reading { db in try BuildRow.filter(Column("title") == manifest.title.rawValue && Column("engine") == manifest.engine.rawValue).fetchAll(db) }
        let ranked = builds.compactMap { build -> (BuildRow, Int)? in
            let sources = Set((try? JSONDecoder().decode([Digest].self, from: Data(build.sources.utf8))) ?? [])
            let shared = sources.intersection(wanted).count
            guard shared > 0, FileManager.default.fileExists(atPath: layout.snapshot(named: build.snapshot).path) else { return nil }
            return (build, shared)
        }.max { a, b in
            (a.1, a.0.platform == manifest.target.platform.rawValue ? 1 : 0, a.0.engineCommit == manifest.engineCommit ? 1 : 0, a.0.finishedAt.timeIntervalSince1970)
                < (b.1, b.0.platform == manifest.target.platform.rawValue ? 1 : 0, b.0.engineCommit == manifest.engineCommit ? 1 : 0, b.0.finishedAt.timeIntervalSince1970)
        }
        guard let best = ranked?.0 else { return nil }
        let samePlatform = best.platform == manifest.target.platform.rawValue
        let kept = samePlatform ? "what it finished is reused" : "its extracted files are reused, its \(best.platform) shaders and pipelines are not"
        return WorkStart(folder: layout.snapshot(named: best.snapshot), name: "build \(best.buildKey)", ownedByFailedJob: false, why: "the finished \(best.platform) build at engine \(best.engineCommit) (\(Self.short(best.buildKey))), the one sharing the most game files: \(kept)")
    }

    static func short(_ id: String) -> String {
        String(id.split(separator: ":").last?.prefix(8) ?? "")
    }

    func build<Output: Sendable>(_ engineJob: EngineJob, job: BuildJobID, _ body: (@escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> Output) async throws(EngineFailure) -> Output {
        let (events, continuation) = AsyncStream.makeStream(of: EngineBuildEvent.self)
        cursor = StepCursor()
        cursor.index = (try? database.reading { db in try StepRow.filter(Column("job") == job.rawValue).fetchCount(db) }) ?? 0
        let consumer = Task {
            for await event in events { await self.handle(event, job: job) }
        }
        let output: Output
        do {
            output = try await body { continuation.yield($0) }
        } catch {
            continuation.finish()
            await consumer.value
            throw error
        }
        continuation.finish()
        await consumer.value
        return output
    }

    private func handle(_ event: EngineBuildEvent, job: BuildJobID) async {
        switch event {
        case let .stepStarted(name, index, count):
            cursor.begin()
            progress = BuildProgress(job: job, requests: [], step: BuildStep(name: name, reused: false), stepIndex: index, stepCount: count, elapsed: .zero, overall: overall.reach(job: job, index: index, count: count, fraction: nil))
            await publishStatus(force: true)
        case let .stepProgress(step):
            guard var running = progress else { return }
            let stepChanged = running.detail != step.detail
            running.progress = step.work
            running.detail = step.detail
            running.countsBytes = step.countsBytes
            running.totalIsEstimate = step.totalIsEstimate
            running.stepRemaining = step.remaining
            running.elapsed = ContinuousClock.now - cursor.started
            running.overall = overall.reach(job: job, index: running.stepIndex, count: running.stepCount, fraction: step.work?.fraction)
            progress = running
            await publishStatus(force: stepChanged)
        case let .stepEnded(outcome):
            let row = StepRow(job: job.rawValue, idx: cursor.index, name: outcome.name, startedAt: cursor.startedAt, elapsedSeconds: outcome.elapsed.seconds, ok: outcome.ok, warning: outcome.warning, reused: outcome.reused, summary: cursor.summary(outcome.summary))
            try? database.writing { db in try row.insert(db) }
            cursor.end()
        case let .partReady(part):
            guard let chunk = try? await ingest(part) else { return }
            readyChunks[job, default: []].append(chunk)
            let waiting = waitingRequests(of: job)
            try? database.writing { db in
                for request in waiting { try Self.queue(BuildChunkReady(request: BuildRequestID(request.id), chunk: chunk), to: PersonID(request.person), in: db) }
            }
            await flush()
        case let .note(text):
            cursor.keep(text)
        }
    }

    private func store(_ output: EngineOutput, of engineJob: EngineJob, job: BuildJobID) async throws(Reason) -> ArtifactManifest {
        var pairs: [(part: EnginePart, chunk: Chunk)] = []
        for part in output.parts {
            pairs.append((part, try await ingest(part)))
        }
        let manifest = engineJob.manifest
        let artifact = ArtifactManifest(engine: manifest.engine, engineCommit: manifest.engineCommit, title: manifest.title, gameBuild: output.gameBuild, buildKey: engineJob.buildKey, chunks: pairs.map(\.chunk), signatureExpires: output.signatureExpires, engineData: try engine.engineData(for: pairs))
        let snapshotName = try ContentStore.fileName(of: engineJob.buildKey)
        let snapshot = layout.snapshot(named: snapshotName)
        try FileCloner.remove(snapshot)
        try FileCloner.move(engineJob.workFolder, to: snapshot)
        let sources = String(decoding: try Wire.encode(Array(BuildKeys.sources(of: manifest)).sorted()), as: UTF8.self)
        let row = BuildRow(buildKey: engineJob.buildKey.rawValue, manifestDigest: try BuildKeys.manifestDigest(manifest).rawValue, title: manifest.title.rawValue, engine: manifest.engine.rawValue, engineCommit: manifest.engineCommit, platform: manifest.target.platform.rawValue, sources: sources, artifact: try Wire.encode(artifact), snapshot: snapshotName, finishedAt: Date(), lastUsedAt: Date())
        try database.writing { db in try row.save(db) }
        return artifact
    }

    func ingest(_ part: EnginePart) async throws(Reason) -> Chunk {
        let stored = try layout.chunks.adopt(part.file)
        let fileID = try await transport.offer(try layout.chunks.url(of: stored), sha256: stored)
        try database.writing { db in try ChunkRow(fileID: fileID.rawValue, stored: stored.rawValue).save(db) }
        return Chunk(role: part.role, digest: fileID, size: try layout.chunks.size(of: stored), variant: part.variant)
    }

    @discardableResult
    private func conclude(_ job: BuildJobID, state: JobState, result: BuildFinished.Result, started: ContinuousClock.Instant, usageBefore: ChildUsage) throws(Reason) -> [AnsweredRequest] {
        let failure: Data? = if case .failed = result { try Wire.encode(result) } else { nil }
        try finish(job, state: state, failure: failure, started: started, usageBefore: usageBefore)
        return try database.writing { db in
            var answered: [AnsweredRequest] = []
            for var request in try RequestRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) {
                try Self.queue(BuildFinished(request: BuildRequestID(request.id), result: result), to: PersonID(request.person), in: db)
                request.state = .answered
                try request.update(db)
                answered.append(AnsweredRequest(id: BuildRequestID(request.id), person: PersonID(request.person), device: try Wire.decode(DeviceInfo.self, from: request.device)))
            }
            return answered
        }
    }

    func finish(_ job: BuildJobID, state: JobState, failure: Data?, started: ContinuousClock.Instant, usageBefore: ChildUsage) throws(Reason) {
        let usage = ChildUsage.now()
        try database.writing { db in
            guard var row = try JobRow.fetchOne(db, key: job.rawValue) else { return }
            row.state = state
            row.finishedAt = Date()
            row.wallSeconds = (ContinuousClock.now - started).seconds
            row.cpuSeconds = usage.cpuSeconds - usageBefore.cpuSeconds
            row.peakMemory = usage.peakMemory
            row.failure = failure
            try row.update(db)
        }
    }

    func update(_ job: BuildJobID, _ change: (inout JobRow) -> Void) throws(Reason) {
        try database.writing { db in
            guard var row = try JobRow.fetchOne(db, key: job.rawValue) else { return }
            change(&row)
            try row.update(db)
        }
    }

    private func waitingRequests(of job: BuildJobID) -> [RequestRow] {
        (try? database.reading { db in try RequestRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) }) ?? []
    }

    /// The builds someone waits for in the order the host makes them, `shown` left out because
    /// its progress is told instead.
    private func queue(without shown: BuildJobID?) -> [QueuedBuild] {
        let open = (try? database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.build.rawValue && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).order(Column("createdAt")).fetchAll(db)
        }) ?? []
        let inOrder = open.filter { $0.state == .running } + open.filter { $0.state != .running }
        return inOrder.enumerated().compactMap { ahead, job in
            let requests = waitingRequests(of: BuildJobID(job.id)).map { BuildRequestID($0.id) }
            return job.id == shown?.rawValue || requests.isEmpty ? nil : QueuedBuild(requests: requests, ahead: ahead)
        }
    }

    func publishStatus(force: Bool) async {
        guard force || ContinuousClock.now - lastStatus >= .seconds(1) else { return }
        lastStatus = ContinuousClock.now
        activityChanged.yield()
        if let running = progress { progress?.requests = waitingRequests(of: running.job).map { BuildRequestID($0.id) } }
        let shown = paused == nil ? progress : nil
        let waitingStates: [JobState] = paused == nil ? [.queued] : [.queued, .running]
        let queued = (try? database.reading { db in try JobRow.filter(waitingStates.map(\.rawValue).contains(Column("state"))).fetchCount(db) }) ?? 0
        let free = (try? FileManager.default.attributesOfFileSystem(forPath: layout.root.path)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        let status = HostStatus(engine: offer.engine, engineCommit: offer.engineCommit, targets: offer.targets, freeBytes: free, queued: queued, jobs: shown.map { [$0] } ?? [], paused: queued > 0 ? paused : nil, queue: queue(without: shown?.job))
        try? await transport.publish(status)
    }
}

extension BuildService {
    /// Runs one of the host's own steps and logs its time beside the engine's.
    func timed<T>(_ name: String, job: BuildJobID, summary: (T) -> String = { _ in "host" }, _ body: () async throws(Reason) -> T) async throws(Reason) -> T {
        let startedAt = Date()
        let started = ContinuousClock.now
        let result = try await body()
        let elapsed = (ContinuousClock.now - started).seconds
        try? database.writing { db in
            let index = try StepRow.filter(Column("job") == job.rawValue).fetchCount(db)
            try StepRow(job: job.rawValue, idx: index, name: name, startedAt: startedAt, elapsedSeconds: elapsed, ok: true, warning: false, reused: nil, summary: summary(result)).insert(db)
        }
        return result
    }
}

struct AnsweredRequest {
    var id: BuildRequestID
    var person: PersonID
    var device: DeviceInfo
}

/// How far a whole job is, each of its planned steps weighing the same. It only ever grows
/// while the same job runs, whatever the engine reports next: a step count that grows, a
/// count that restarts inside a step, or a step the engine runs outside its numbered ones.
struct OverallProgress {
    private var job: BuildJobID?
    private var reached: Double?

    mutating func reach(job: BuildJobID, index: Int, count: Int, fraction: Double?) -> Double? {
        if self.job != job {
            self.job = job
            reached = nil
        }
        guard count > 0 else { return reached }
        let now = (Double(index) + min(max(fraction ?? 0, 0), 1)) / Double(count)
        reached = min(max(reached ?? 0, now), 0.99)
        return reached
    }
}

struct StepCursor {
    static let notesPerStep = 4

    var index = 0
    var startedAt = Date()
    var started = ContinuousClock.now
    var notes: [String] = []

    /// Keeps what the engine said while the step ran about a result it could not reuse or a
    /// problem it went on from, so the step's row says why, not only how long.
    mutating func keep(_ text: String) {
        guard text.hasPrefix("[NOTE] ") || text.hasPrefix("[RED] "), notes.count < Self.notesPerStep else { return }
        notes.append(String(text.prefix(300)))
    }

    func summary(_ engine: String) -> String {
        ([engine] + notes).filter { !$0.isEmpty }.joined(separator: "; ")
    }

    mutating func begin() {
        notes = []
        startedAt = Date()
        started = ContinuousClock.now
    }

    mutating func end() {
        index += 1
    }
}

extension Duration {
    public var seconds: Double {
        let (whole, fraction) = components
        return Double(whole) + Double(fraction) / 1e18
    }
}
