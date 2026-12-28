import Foundation
import GRDB
import PotooInterface

extension BuildService {
    func run(_ row: JobRow) async {
        let job = BuildJobID(row.id)
        let cost = JobCost()
        do {
            let manifest = try Wire.decode(BuildManifest.self, from: row.manifest)
            let engine = try builder(for: manifest.engine)
            let toolchain = try await timed("read the toolchain", job: job) { () async throws(Reason) in try await engine.toolchain(for: manifest) }
            let key = try BuildKeys.buildKey(manifest: Digest(row.manifestDigest), toolchain: toolchain, layers: try layers(of: manifest))
            try begin(job) { $0.buildKey = key.rawValue }
            let artifact: ArtifactManifest
            if let built = try usableArtifact(for: key) {
                artifact = built
            } else {
                let staged = try await timed("stage the sources and the build folder", job: job, summary: { "host: started from \($0.startedFrom)" }) { () async throws(Reason) in try prepare(job, manifest: manifest, buildKey: key, toolchain: toolchain) }
                let engineJob = staged.job
                let output = try await build(engineJob, job: job) { events async throws(EngineFailure) in
                    try await engine.build(engineJob, events: events)
                }
                artifact = try await timed("store the chunks", job: job) { () async throws(Reason) in try await store(output, of: engineJob, job: job) }
            }
            let answered = try conclude(job, .built, .built(artifact), cost)
            try FileCloner.remove(layout.job(job))
            for request in answered {
                await planPipelines(for: request.id, person: request.person, device: request.device, artifact: artifact, manifest: manifest)
            }
        } catch where requeued(job, after: error) {
        } catch let failure as EngineFailure {
            let state: JobState = failure.reason == .cancelled ? .cancelled : .failed
            log.attempt("end-job") { try conclude(job, state, .failed(step: failure.step, logTail: failure.logTail, reason: failure.reason), cost) }
        } catch {
            log.attempt("end-job") { try conclude(job, .failed, .failed(step: "prepare", logTail: [], reason: Reason(error)), cost) }
        }
        if interrupted == job { interrupted = nil }
        progress = nil
        await publishStatus(force: true)
    }

    func stagedInputs(for manifest: BuildManifest) throws(Reason) -> (packages: URL, codeMods: [URL]) {
        let sources = try packages(for: manifest)
        let packages = sources.map { Digest($0.digest) }
        try freeze(Set(packages))
        for package in packages where !layout.sources.contains(package) {
            throw Reason.notFound.with(["source": package.rawValue])
        }
        let modNames = try database.reading { db in
            Dictionary(uniqueKeysWithValues: try CodeModRow.filter(manifest.codeMods.map(\.rawValue).contains(Column("digest"))).fetchAll(db).map { (Digest($0.digest), $0.name) })
        }
        let staging = Staging(layout: layout)
        let packageFolder = try staging.packages(packages, extensions: Dictionary(uniqueKeysWithValues: sources.map { (Digest($0.digest), URL(filePath: $0.name).pathExtension.lowercased()) }))
        var codeMods: [URL] = []
        for mod in manifest.codeMods {
            guard let name = modNames[mod], layout.sources.contains(mod) else { throw Reason.notFound.with(["source": mod.rawValue]) }
            codeMods.append(try staging.codeMod(mod, name: name))
        }
        return (packageFolder, codeMods)
    }

    private func packages(for manifest: BuildManifest) throws(Reason) -> [SourceRow] {
        let named = [(manifest.base, SourceDescription.Kind.base)] + (manifest.update.map { [($0, .update)] } ?? []) + manifest.dlc.map { ($0, .dlc) }
        let all = BuildKeys.packages(of: manifest).union(try layers(of: manifest))
        let rows = try database.reading { db in try SourceRow.fetchAll(db, keys: all.map(\.rawValue)) }
        let known = Dictionary(uniqueKeysWithValues: rows.map { ($0.digest, $0) })
        for (package, kind) in named {
            guard let row = known[package.rawValue] else { throw Reason.notFound.with(["source": package.rawValue]) }
            guard row.kind == kind, row.title.map(TitleID.init(rawValue:)) == manifest.title else {
                throw Reason.malformed.with(["source": package.rawValue])
            }
        }
        guard try builder(for: manifest.engine).combines(rows, at: manifest.engineCommit) else {
            throw Reason.unsupported.with(["packages": rows.map(\.name).sorted().joined(separator: ", ")])
        }
        return rows
    }

    struct StagedJob {
        var job: EngineJob
        var startedFrom: String
    }

    private func prepare(_ job: BuildJobID, manifest: BuildManifest, buildKey: Digest, toolchain: Toolchain) throws(Reason) -> StagedJob {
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
        return StagedJob(job: EngineJob(manifest: manifest, buildKey: buildKey, workFolder: work, outputFolder: output, packageFolder: packageFolder, codeMods: codeMods, cover: try shopCover(of: manifest.title), earlier: try earlierBuilds(for: manifest), toolchain: toolchain), startedFrom: startedFrom)
    }

    private func earlierBuilds(for manifest: BuildManifest) throws(Reason) -> [EarlierBuild] {
        let (builds, stored) = try database.reading { db in
            (try BuildRow.filter(Column("engine") == manifest.engine.rawValue && Column("platform") == manifest.target.platform.rawValue).order(Column("finishedAt").desc).fetchAll(db),
             try ChunkRow.fetchAll(db))
        }
        let names = Dictionary(stored.map { ($0.fileID, Digest($0.stored)) }, uniquingKeysWith: { first, _ in first })
        return (builds.filter { $0.title == manifest.title.rawValue } + builds.filter { $0.title != manifest.title.rawValue }).compactMap { build in
            guard let artifact = try? Wire.decode(ArtifactManifest.self, from: build.artifact) else { return nil }
            let files = artifact.chunks.compactMap { chunk -> (Digest, URL)? in
                guard let name = names[chunk.digest.rawValue], layout.chunks.contains(name), let url = try? layout.chunks.url(of: name) else { return nil }
                return (chunk.digest, url)
            }
            return EarlierBuild(engineData: artifact.engineData, files: Dictionary(files, uniquingKeysWith: { first, _ in first }))
        }
    }

    struct WorkStart {
        var folder: URL
        var name: String
        var ownedByFailedJob: Bool
        var why: String
    }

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
        cursor.index = log.attempt("count-steps") { try database.reading { db in try StepRow.filter(Column("job") == job.rawValue).fetchCount(db) } } ?? 0
        forecast = log.attempt("read-past-builds") { try pastBuilds(like: engineJob.manifest) }
        timeLeft = SteadyTimeLeft()
        let consumer = Task {
            for await event in events { await self.handle(event, job: job) }
        }
        let clock = Task {
            while (try? await Task.sleep(for: .seconds(2))) != nil { await self.tick() }
        }
        defer { clock.cancel() }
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

    private static let pastBuildsRead = 100

    private func pastBuilds(like manifest: BuildManifest) throws(Reason) -> BuildForecast {
        let jobs = try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.build.rawValue && Column("state") == JobState.built.rawValue).order(Column("finishedAt").desc).fetchAll(db)
        }.filter { job in
            guard let built = try? Wire.decode(BuildManifest.self, from: job.manifest) else { return false }
            return built.engine == manifest.engine && built.target.platform == manifest.target.platform
        }.prefix(Self.pastBuildsRead)
        let steps = try database.reading { db in
            try StepRow.filter(jobs.map(\.id).contains(Column("job"))).order(Column("idx")).fetchAll(db)
        }
        let taken = Dictionary(grouping: steps, by: \.job)
        return BuildForecast(title: manifest.title, past: jobs.compactMap { job in
            guard let built = try? Wire.decode(BuildManifest.self, from: job.manifest), let steps = taken[job.id] else { return nil }
            return BuildForecast.Past(title: built.title, steps: steps.map { BuildForecast.Step($0.name, $0.elapsedSeconds) })
        })
    }

    private func tick() async {
        guard progress != nil else { return }
        tellTime()
        await publishStatus(force: false)
    }

    private func tellTime() {
        guard var running = progress else { return }
        let now = ContinuousClock.now
        running.elapsed = now - cursor.started
        let pace = cursor.pace.remaining(at: now)
        running.remaining = timeLeft.follow(forecast?.remaining(in: running.step.name, after: running.elapsed, pace: pace, fraction: cursor.pace.fraction), isPaced: pace != nil, at: now)
        progress = running
    }

    private func handle(_ event: EngineBuildEvent, job: BuildJobID) async {
        switch event {
        case let .stepStarted(name, index, count, share):
            cursor.begin(share: share)
            timeLeft.isPaced = false
            progress = BuildProgress(job: job, requests: [], step: BuildStep(name: name, reused: false), stepIndex: index, stepCount: count, elapsed: .zero, overall: overall.reach(job: job, index: index, count: count, share: share, part: nil, fraction: nil))
            tellTime()
            await publishStatus(force: true)
        case let .stepProgress(step):
            guard var running = progress else { return }
            let stepChanged = running.detail != step.detail
            running.progress = step.work
            running.detail = step.detail
            running.countsBytes = step.countsBytes
            running.unit = step.unit
            running.totalIsEstimate = step.totalIsEstimate
            running.overall = overall.reach(job: job, index: running.stepIndex, count: running.stepCount, share: cursor.share, part: step.detail, fraction: step.work?.fraction)
            progress = running
            cursor.pace.count(step.work, reused: step.reused, in: step.detail, at: .now)
            tellTime()
            await publishStatus(force: stepChanged)
        case let .stepEnded(outcome):
            let row = StepRow(job: job.rawValue, idx: cursor.index, name: outcome.name, startedAt: cursor.startedAt, elapsedSeconds: outcome.elapsed.seconds, ok: outcome.ok, warning: outcome.warning, reused: outcome.reused, summary: cursor.summary(outcome.summary))
            log.attempt("keep-step") { try database.writing { db in try row.insert(db) } }
            cursor.end()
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
        let artifact = ArtifactManifest(engine: manifest.engine, engineCommit: manifest.engineCommit, title: manifest.title, gameBuild: output.gameBuild, buildKey: engineJob.buildKey, chunks: pairs.map(\.chunk), engineData: try builder(for: manifest.engine).engineData(for: pairs), compiler: engineJob.toolchain.compiler)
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
    private func conclude(_ job: BuildJobID, _ state: JobState, _ result: BuildFinished.Result, _ cost: JobCost) throws(Reason) -> [AnsweredRequest] {
        try database.writing { db in
            try Self.end(job, state, result, cost, in: db)
            return try Self.answerRequests(of: job, result, in: db)
        }
    }

    static func end(_ job: BuildJobID, _ state: JobState, _ result: BuildFinished.Result?, _ cost: JobCost, in db: Database) throws {
        guard var row = try JobRow.fetchOne(db, key: job.rawValue) else { return }
        row.state = state
        row.finishedAt = Date()
        (row.wallSeconds, row.cpuSeconds, row.peakMemory) = cost.soFar()
        if let result, case .failed = result { row.failure = try Wire.encode(result) } else { row.failure = nil }
        try row.update(db)
    }

    func begin(_ job: BuildJobID, _ change: (inout JobRow) -> Void = { _ in }) throws(Reason) {
        try update(job) { row in
            if row.state.isOpen { row.state = .running }
            row.startedAt = Date()
            change(&row)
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
        log.attempt("waiting-requests") { try database.reading { db in try RequestRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) } } ?? []
    }

    private func queue(without shown: BuildJobID?) -> [QueuedBuild] {
        let open = log.attempt("open-jobs") {
            try database.reading { db in
                try JobRow.filter(Column("kind") == JobKind.build.rawValue && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).order(Column("createdAt")).fetchAll(db)
            }
        } ?? []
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
        let queued = log.attempt("count-jobs") { try database.reading { db in try JobRow.filter(waitingStates.map(\.rawValue).contains(Column("state"))).fetchCount(db) } } ?? 0
        let free = (try? FileManager.default.attributesOfFileSystem(forPath: layout.root.path)[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        let status = HostStatus(freeBytes: free, queued: queued, jobs: shown.map { [$0] } ?? [], paused: queued > 0 ? paused : nil, queue: queue(without: shown?.job))
        await log.attempt("publish-status") { try await transport.publish(status) }
    }
}

extension BuildService {
    func timed<T>(_ name: String, job: BuildJobID, summary: (T) -> String = { _ in "host" }, _ body: () async throws(Reason) -> T) async throws(Reason) -> T {
        let startedAt = Date()
        let started = ContinuousClock.now
        let result = try await body()
        let elapsed = (ContinuousClock.now - started).seconds
        let told = summary(result)
        log.attempt("keep-step") {
            try database.writing { db in
                let index = try StepRow.filter(Column("job") == job.rawValue).fetchCount(db)
                try StepRow(job: job.rawValue, idx: index, name: name, startedAt: startedAt, elapsedSeconds: elapsed, ok: true, warning: false, reused: nil, summary: told).insert(db)
            }
        }
        return result
    }
}

struct JobCost {
    private let started = ContinuousClock.now
    private let before = ChildUsage.now()

    func soFar() -> (wall: Double?, cpu: Double?, peakMemory: Int64?) {
        let now = ChildUsage.now()
        return ((ContinuousClock.now - started).seconds, now.cpuSeconds - before.cpuSeconds, now.peakMemory)
    }
}

/// A step of the engine goes through named parts that each count from nothing (a cache check, then
/// the compiling), and how many are still to come isn't known, so each takes half of what the step
/// has left.
struct OverallProgress {
    private struct Part: Equatable {
        var index: Int
        var name: String?
    }

    private var job: BuildJobID?
    private var reached: Double?
    private var part: Part?
    private var partStart = 0.0

    init(job: BuildJobID? = nil) {
        self.job = job
    }

    mutating func reach(job: BuildJobID, index: Int, count: Int, share: ClosedRange<Double>?, part name: String?, fraction: Double?) -> Double? {
        if self.job != job { self = OverallProgress(job: job) }
        guard count > 0 else { return reached }
        let share = share ?? Double(index) / Double(count) ... Double(index + 1) / Double(count)
        let current = Part(index: index, name: name)
        if part != current {
            part = current
            partStart = max(reached ?? 0, share.lowerBound)
        }
        let left = max(share.upperBound - partStart, 0)
        let now = partStart + (name == nil ? left : left / 2) * min(max(fraction ?? 0, 0), 1)
        reached = min(max(reached ?? 0, now), 0.99)
        return reached
    }
}

struct StepCursor {
    static let notesPerStep = 4

    var index = 0
    var share: ClosedRange<Double>?
    var startedAt = Date()
    var started = ContinuousClock.now
    var pace = StepPace()
    var notes: [String] = []

    mutating func keep(_ text: String) {
        guard notes.count < Self.notesPerStep else { return }
        notes.append(String(text.prefix(300)))
    }

    func summary(_ engine: String) -> String {
        ([engine] + notes).filter { !$0.isEmpty }.joined(separator: "; ")
    }

    mutating func begin(share: ClosedRange<Double>?) {
        self.share = share
        notes = []
        startedAt = Date()
        started = ContinuousClock.now
        pace = StepPace()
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
