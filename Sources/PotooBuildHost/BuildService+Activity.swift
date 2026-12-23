import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// The host's open jobs, its newest `recent` finished ones and the builds it stores. People
    /// are named by their ids; whoever shows it puts names to them.
    public func activity(recent: Int = 40) throws(Reason) -> HostActivity {
        let running = progress
        let paused = paused
        let commit = offer.engineCommit
        return try database.reading { db in
            let open = try JobRow.filter([JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).order(Column("createdAt")).fetchAll(db)
            let closed = try JobRow.filter(![JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).order(Column("finishedAt").desc).limit(recent).fetchAll(db)
            let names = try Self.names(db)
            let jobs = try (open.sorted { ($0.state == .running ? 0 : 1, $0.createdAt) < ($1.state == .running ? 0 : 1, $1.createdAt) } + closed).compactMap { row -> HostJob? in
                guard let manifest = try? Wire.decode(BuildManifest.self, from: row.manifest), let state = HostJob.State(rawValue: row.state.rawValue) else { return nil }
                var job = HostJob(id: row.id, kind: row.kind == .build ? .game : .pipelines, state: state, title: manifest.title, name: names[manifest.title.rawValue] ?? manifest.title.rawValue, platform: manifest.target.platform, engineCommit: manifest.engineCommit, created: row.createdAt, started: row.startedAt, finished: row.finishedAt)
                job.askedBy = try String.fetchAll(db, sql: "SELECT DISTINCT person FROM request WHERE job = ? ORDER BY receivedAt", arguments: [row.id])
                job.steps = try StepRow.filter(Column("job") == row.id).order(Column("idx")).fetchAll(db).map {
                    HostJob.Step(name: $0.name, seconds: $0.elapsedSeconds, ok: $0.ok, summary: $0.summary)
                }
                if let running, running.job.rawValue == row.id { job.progress = running }
                if let data = row.failure, case .failed(let step, let logTail, let reason)? = try? Wire.decode(BuildFinished.Result.self, from: data) {
                    job.failedStep = step
                    job.logTail = logTail
                    job.reason = reason.code
                }
                return job
            }
            var sizes: [String: Int64] = [:]
            let builds = try BuildRow.order(Column("title"), Column("platform"), Column("finishedAt").desc).fetchAll(db).compactMap { row -> StoredBuild? in
                guard let artifact = try? Wire.decode(ArtifactManifest.self, from: row.artifact), let platform = Platform(rawValue: row.platform) else { return nil }
                for chunk in artifact.chunks { sizes[chunk.digest.rawValue] = chunk.size }
                return StoredBuild(id: row.buildKey, title: TitleID(row.title), name: names[row.title] ?? row.title, platform: platform, engineCommit: row.engineCommit, bytes: artifact.chunks.map(\.size).reduce(0, +), finished: row.finishedAt, lastUsed: row.lastUsedAt)
            }
            return HostActivity(jobs: jobs, builds: builds, engineCommit: commit, storedBytes: sizes.values.reduce(0, +), paused: paused)
        }
    }

    private static func names(_ db: Database) throws -> [String: String] {
        let sources = try SourceRow.filter(Column("title") != nil).order(Column("title"), Column("version")).fetchAll(db)
        let named = try storedNames(db)
        return Dictionary(grouping: sources) { $0.title ?? "" }.compactMapValues { rows in
            rows.last { $0.kind == .base }.map { name(of: $0, updates: rows, in: named).resolved() }
        }
    }

    /// Carries out what the owner said about a job or a stored build.
    public func carryOut(_ order: HostOrder) async throws(Reason) {
        switch order {
        case .cancel(let job): try await cancel(job: BuildJobID(job))
        case .buildAgain(let job): try await buildAgain(BuildJobID(job))
        case .build(let title, let platform): try await buildAhead(title, for: platform)
        case .delete(let build): try delete(build: Digest(build))
        case .answer: break
        }
        activityChanged.yield()
    }

    func cancel(job: BuildJobID) async throws(Reason) {
        if abandon(job) { return }
        try database.writing { db in
            guard var row = try JobRow.fetchOne(db, key: job.rawValue), row.state == .queued else { return }
            row.state = .cancelled
            row.finishedAt = Date()
            try row.update(db)
            for var request in try RequestRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) {
                try Self.queue(BuildFinished(request: BuildRequestID(request.id), result: .failed(step: "queue", logTail: [], reason: .cancelled)), to: PersonID(request.person), in: db)
                request.state = .answered
                try request.update(db)
            }
            for var waiter in try PipelineWaiterRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) {
                try Self.queue(PipelineFailed(request: BuildRequestID(waiter.request), reason: .cancelled), to: PersonID(waiter.person), in: db)
                waiter.state = .answered
                try waiter.update(db)
            }
        }
        await flush()
        await publishStatus(force: true)
    }

    func buildAgain(_ job: BuildJobID) async throws(Reason) {
        let queued = try database.writing { db -> Bool in
            guard let row = try JobRow.fetchOne(db, key: job.rawValue), row.kind == .build, !row.state.isOpen, row.state != .built else { return false }
            let open = try JobRow.filter(Column("kind") == JobKind.build.rawValue && Column("manifestDigest") == row.manifestDigest && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).fetchCount(db)
            guard open == 0 else { return false }
            try JobRow(id: BuildJobID.random().rawValue, manifestDigest: row.manifestDigest, manifest: row.manifest, buildKey: nil, state: .queued, createdAt: Date()).insert(db)
            return true
        }
        if queued { await takeUpWork() }
    }

    func buildAhead(_ title: TitleID, for platform: Platform) async throws(Reason) {
        guard let game = try await catalog().games.first(where: { $0.title == title }), let target = offer.targets.first(where: { $0.platform == platform }) else {
            throw Reason.notFound.with(["title": title.rawValue])
        }
        let manifest = BuildManifest(title: title, engine: offer.engine, engineCommit: offer.engineCommit, target: target, base: game.base, update: game.versions.last?.update, dlc: game.dlc.map(\.digest))
        let digest = try BuildKeys.manifestDigest(manifest)
        guard try openJob(for: digest) == nil, try await finishedArtifact(for: manifest, manifestDigest: digest) == nil else { return }
        let bytes = try manifest.canonicalBytes()
        try database.writing { db in
            try JobRow(id: BuildJobID.random().rawValue, manifestDigest: digest.rawValue, manifest: bytes, buildKey: nil, state: .queued, createdAt: Date()).insert(db)
        }
        await takeUpWork()
    }

    /// Forgets a stored build and removes its kept folder and every stored file nothing else
    /// refers to: another build, a pipeline archive or a game's art may share a file with it. When a
    /// record can't be read, what it refers to is unknown, so nothing is deleted.
    func delete(build key: Digest) throws(Reason) {
        let removed = try database.writing { db -> (snapshot: String?, files: [String]) in
            guard let row = try BuildRow.fetchOne(db, key: key.rawValue) else { return (nil, []) }
            try row.delete(db)
            let own = Set(try Self.stored(ArtifactManifest.self, row.artifact).chunks.map(\.digest.rawValue))
            var kept = Set<String>()
            for other in try BuildRow.fetchAll(db) {
                kept.formUnion(try Self.stored(ArtifactManifest.self, other.artifact).chunks.map(\.digest.rawValue))
            }
            for pipeline in try PipelineRow.fetchAll(db) {
                kept.insert(try Self.stored(Chunk.self, pipeline.chunk).digest.rawValue)
            }
            let chunks = try ChunkRow.fetchAll(db)
            var needed = Set(chunks.filter { kept.contains($0.fileID) }.map(\.stored))
            for control in try ControlRow.fetchAll(db) {
                needed.formUnion(try Self.stored([String: CoverImage].self, control.covers).values.map(\.digest.rawValue))
            }
            needed.formUnion(try BannerRow.fetchAll(db).compactMap(\.stored))
            let gone = Set(chunks.filter { own.contains($0.fileID) }.map(\.stored)).subtracting(needed)
            try ChunkRow.filter(gone.contains(Column("stored"))).deleteAll(db)
            let shared = try BuildRow.filter(Column("snapshot") == row.snapshot).fetchCount(db)
            return (shared == 0 ? row.snapshot : nil, Array(gone))
        }
        for file in removed.files { try layout.chunks.remove(Digest(file)) }
        if let snapshot = removed.snapshot { try FileCloner.remove(layout.snapshot(named: snapshot)) }
    }

    private static func stored<Value: Decodable>(_ type: Value.Type, _ data: Data) throws(Reason) -> Value {
        do {
            return try Wire.decode(type, from: data)
        } catch {
            throw Reason.unreadableData.with(["record": String(describing: type)])
        }
    }
}
