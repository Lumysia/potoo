import Foundation
import GRDB
import PotooInterface

extension BuildService {
    func planPipelines(for request: BuildRequestID, person: PersonRef, device: DeviceInfo, artifact: ArtifactManifest, manifest: BuildManifest) async {
        guard pipelineArchives, (try? builder(for: artifact.engine))?.makesPipelines(artifact) == true else { return }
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
            log.attempt("refuse-archive") {
                try database.writing { db in try Self.queue(PipelineFailed(request: request, reason: error), to: person, in: db) }
            }
            queued = false
        }
        if queued { await takeUpWork() }
        await flush()
    }

    /// The engine commit counts because its rules say which pipelines the build asks for and how it
    /// checks a bundled archive.
    func pipelineKey(for artifact: ArtifactManifest, manifest: BuildManifest, architecture: String) async throws(Reason) -> Digest {
        let libraries = artifact.chunks.filter { $0.role == .shaderLibrary }.map(\.digest).sorted()
        let toolchain = try await builder(for: manifest.engine).toolchain(for: manifest)
        return .sha256(of: try Wire.encode(PipelineKeyParts(libraries: libraries, engineCommit: manifest.engineCommit, architecture: architecture, minimumOS: manifest.target.minimumOS, toolchain: toolchain.components)))
    }

    func runPipelines(_ row: JobRow) async {
        let job = BuildJobID(row.id)
        let cost = JobCost()
        do {
            guard let architecture = row.architecture, let buildKey = row.buildKey.map({ Digest($0) }) else {
                throw Reason.malformed.with(["job": row.id])
            }
            let manifest = try Wire.decode(BuildManifest.self, from: row.manifest)
            try begin(job)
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
            let engine = try builder(for: manifest.engine)
            let engineJob = EngineJob(manifest: manifest, buildKey: buildKey, workFolder: work, outputFolder: output, packageFolder: inputs.packages, codeMods: inputs.codeMods, toolchain: try await engine.toolchain(for: manifest))
            let part = try await build(engineJob, job: job) { events async throws(EngineFailure) in
                try await engine.buildPipelines(engineJob, architecture: architecture, events: events)
            }
            let chunk = try await ingest(part)
            try database.writing { db in
                try PipelineRow(key: row.manifestDigest, chunk: try Wire.encode(chunk)).save(db)
                try Self.end(job, .built, nil, cost, in: db)
                try Self.answerPipelineWaiters(of: job, in: db) { PipelineReady(request: $0, chunk: chunk) }
            }
            try keepAsSnapshot(work, of: buildKey, in: folder)
            try FileCloner.remove(folder)
        } catch where requeued(job, after: error) {
        } catch {
            let failure = error as? EngineFailure
            let reason = failure?.reason ?? Reason(error)
            let result = BuildFinished.Result.failed(step: failure?.step ?? "pipelines", logTail: failure?.logTail ?? [], reason: reason)
            log.attempt("end-archive") {
                try database.writing { db in
                    try Self.end(job, reason == .cancelled ? .cancelled : .failed, result, cost, in: db)
                    try Self.answerPipelineWaiters(of: job, in: db) { PipelineFailed(request: $0, reason: reason) }
                }
            }
        }
        if interrupted == job { interrupted = nil }
        progress = nil
        await publishStatus(force: true)
    }

    /// Replaces the build's snapshot, so later builds cloned from it reuse the engine's archive
    /// work.
    private func keepAsSnapshot(_ work: URL, of buildKey: Digest, in folder: URL) throws(Reason) {
        let snapshot = layout.snapshot(named: try ContentStore.fileName(of: buildKey))
        if FileManager.default.fileExists(atPath: snapshot.path) {
            try FileCloner.move(snapshot, to: folder.appending(path: "replaced"))
        }
        try FileCloner.move(work, to: snapshot)
    }

    private func earlierAttempt(at key: String, excluding job: BuildJobID) throws(Reason) -> URL? {
        let attempts = try database.reading { db in
            try JobRow.filter(Column("kind") == JobKind.pipelines.rawValue && Column("manifestDigest") == key && Column("id") != job.rawValue && [JobState.failed.rawValue, JobState.cancelled.rawValue].contains(Column("state"))).order(Column("createdAt").desc).fetchAll(db)
        }
        return attempts.map { layout.job(BuildJobID($0.id)).appending(path: "work") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

private struct PipelineKeyParts: Encodable {
    var libraries: [Digest]
    var engineCommit: String
    var architecture: String
    var minimumOS: OSVersion
    var toolchain: [String: String]
}
