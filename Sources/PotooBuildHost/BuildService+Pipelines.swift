import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// Makes sure the device that asked for `artifact` gets a pipeline archive for its GPU: at
    /// once when one exists for the same shader libraries and architecture, else from a job queued
    /// behind every build, shared by everyone who needs the same archive. A host whose owner has
    /// archives off answers none and queues nothing.
    func planPipelines(for request: BuildRequestID, person: PersonID, device: DeviceInfo, artifact: ArtifactManifest, manifest: BuildManifest) async {
        guard pipelineArchives, engine.makesPipelines(artifact) else { return }
        let queued: Bool
        do {
            let key = try await pipelineKey(for: artifact, manifest: manifest, architecture: device.gpuArchitecture)
            queued = try database.writing { db in
                guard try PipelineWaiterRow.fetchOne(db, key: request.rawValue) == nil else { return false }
                if let done = try PipelineRow.fetchOne(db, key: key.rawValue) {
                    try PipelineWaiterRow(request: request.rawValue, person: person.rawValue, job: nil, state: .answered).insert(db)
                    try Self.queue(PipelineReady(request: request, chunk: try Wire.decode(Chunk.self, from: done.chunk)), to: person, in: db)
                    return false
                }
                let open = try JobRow.filter(Column("kind") == JobKind.pipelines.rawValue && Column("manifestDigest") == key.rawValue && [JobState.queued.rawValue, JobState.running.rawValue].contains(Column("state"))).fetchOne(db)
                let job = open?.id ?? BuildJobID.random().rawValue
                if open == nil {
                    try JobRow(id: job, kind: .pipelines, architecture: device.gpuArchitecture, manifestDigest: key.rawValue, manifest: try manifest.canonicalBytes(), buildKey: artifact.buildKey.rawValue, state: .queued, createdAt: Date()).insert(db)
                }
                try PipelineWaiterRow(request: request.rawValue, person: person.rawValue, job: job, state: .waiting).insert(db)
                return open == nil
            }
        } catch {
            try? database.writing { db in
                try Self.queue(PipelineFailed(request: request, reason: error), to: person, in: db)
            }
            queued = false
        }
        if queued { startWorker() }
        await flush()
    }

    /// What decides an archive: the shader libraries it is made from, the engine commit (whose rules
    /// and tables say which pipelines the build's code asks for, and how it checks a bundled archive),
    /// the GPU, the lowest OS and the toolchain. An engine update that changes none of what the archive
    /// is compiled from costs a short run, since the build folder keeps the engine's own archive work.
    func pipelineKey(for artifact: ArtifactManifest, manifest: BuildManifest, architecture: String) async throws(Reason) -> Digest {
        let libraries = artifact.chunks.filter { $0.role == .shaderLibrary }.map(\.digest).sorted()
        let toolchain = try await engine.toolchain(for: manifest)
        return .sha256(of: try Wire.encode(PipelineKeyParts(libraries: libraries, engineCommit: manifest.engineCommit, architecture: architecture, minimumOS: manifest.target.minimumOS, toolchain: toolchain.components)))
    }

    func runPipelines(_ row: JobRow) async {
        let job = BuildJobID(row.id)
        let started = ContinuousClock.now
        let usageBefore = ChildUsage.now()
        do {
            guard let architecture = row.architecture, let buildKey = row.buildKey.map({ Digest($0) }) else {
                throw Reason.malformed.with(["job": row.id])
            }
            let manifest = try Wire.decode(BuildManifest.self, from: row.manifest)
            try update(job) { $0.state = .running; $0.startedAt = Date() }
            let folder = layout.job(job)
            let work = folder.appending(path: "work")
            let output = folder.appending(path: "out")
            try FileCloner.remove(output)
            if !FileManager.default.fileExists(atPath: work.path), let earlier = try earlierAttempt(at: row.manifestDigest, excluding: job) {
                try FileCloner.move(earlier, to: work)
                try update(job) { $0.clonedFrom = "an earlier attempt" }
            }
            if !FileManager.default.fileExists(atPath: work.path) {
                let snapshot = layout.snapshot(named: try ContentStore.fileName(of: buildKey))
                guard FileManager.default.fileExists(atPath: snapshot.path) else { throw Reason.notFound.with(["build": buildKey.rawValue]) }
                try FileCloner.clone(snapshot, to: work)
                try update(job) { $0.clonedFrom = "build \(buildKey.rawValue)" }
            }
            let inputs = try stagedInputs(for: manifest)
            let engineJob = EngineJob(manifest: manifest, buildKey: buildKey, workFolder: work, outputFolder: output, packageFolder: inputs.packages, codeMods: inputs.codeMods)
            let part = try await build(engineJob, job: job) { events async throws(EngineFailure) in
                try await self.engine.buildPipelines(engineJob, architecture: architecture, events: events)
            }
            let chunk = try await ingest(part)
            try database.writing { db in try PipelineRow(key: row.manifestDigest, chunk: try Wire.encode(chunk)).save(db) }
            try answerPipelineWaiters(of: job) { PipelineReady(request: $0, chunk: chunk) }
            try finish(job, state: .built, failure: nil, started: started, usageBefore: usageBefore)
            try keepAsSnapshot(work, of: buildKey, in: folder)
            try FileCloner.remove(folder)
        } catch let failure as EngineFailure where failure.reason == .cancelled && interrupted == job {
            try? update(job) { $0.state = .queued }
        } catch {
            let failure = error as? EngineFailure
            let reason = failure?.reason ?? (error as? Reason) ?? Reason(error)
            try? answerPipelineWaiters(of: job) { PipelineFailed(request: $0, reason: reason) }
            let result = BuildFinished.Result.failed(step: failure?.step ?? "pipelines", logTail: failure?.logTail ?? [], reason: reason)
            try? finish(job, state: reason == .cancelled ? .cancelled : .failed, failure: try? Wire.encode(result), started: started, usageBefore: usageBefore)
        }
        if interrupted == job { interrupted = nil }
        progress = nil
        await publishStatus(force: true)
    }

    /// The archive job's folder is the build's folder plus the engine's archive work, so it replaces
    /// the build's snapshot: later builds cloned from it, and their archive jobs, reuse that work.
    private func keepAsSnapshot(_ work: URL, of buildKey: Digest, in folder: URL) throws(Reason) {
        let snapshot = layout.snapshot(named: try ContentStore.fileName(of: buildKey))
        if FileManager.default.fileExists(atPath: snapshot.path) {
            try FileCloner.move(snapshot, to: folder.appending(path: "replaced"))
        }
        try FileCloner.move(work, to: snapshot)
    }

    /// The kept folder of a failed or cancelled archive job with the same key, whose finished batches the engine reuses.
    private func earlierAttempt(at key: String, excluding job: BuildJobID) throws(Reason) -> URL? {
        let attempts = try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.pipelines.rawValue && Column("manifestDigest") == key && Column("id") != job.rawValue && [JobState.failed.rawValue, JobState.cancelled.rawValue].contains(Column("state"))).order(Column("createdAt").desc).fetchAll(db)
        }
        return attempts.map { layout.job(BuildJobID($0.id)).appending(path: "work") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func answerPipelineWaiters<Kind: DataKind>(of job: BuildJobID, _ message: (BuildRequestID) -> Kind) throws(Reason) {
        try database.writing { db in
            for var waiter in try PipelineWaiterRow.filter(Column("job") == job.rawValue && Column("state") == RequestState.waiting.rawValue).fetchAll(db) {
                try Self.queue(message(BuildRequestID(waiter.request)), to: PersonID(waiter.person), in: db)
                waiter.state = .answered
                try waiter.update(db)
            }
        }
    }
}

private struct PipelineKeyParts: Encodable {
    var libraries: [Digest]
    var engineCommit: String
    var architecture: String
    var minimumOS: OSVersion
    var toolchain: [String: String]
}
