import Foundation
import PotooInterface

/// A build host in the fake world: a person that answers build requests with made-up chunks.
/// Same manifests share one job and a finished manifest is answered at once, as a real host does.
public actor FakeBuildHost {
    private struct Job {
        var id: BuildJobID
        var manifest: BuildManifest
        var requesters: [BuildRequestID: PersonID]
    }

    public nonisolated let id: PersonID
    public nonisolated let name: String
    public nonisolated let origin: BuildHost.Origin
    private let world: FakeWorld
    private var catalog: HostCatalog
    private let steps: [String]
    private var devices: [BuildRequestID: DeviceInfo] = [:]
    private var archives: [String: Chunk] = [:]
    private var pipelineFailure: Reason?
    private var holdsJobs = false
    private var paused: Reason?
    private var failure: (step: String, reason: Reason)?
    private var jobs: [Digest: Job] = [:]
    private var built: [Digest: ArtifactManifest] = [:]
    private var finished: [(manifest: BuildManifest, artifact: ArtifactManifest)] = []
    private var waiting: [Digest] = []
    private var queuedBuilds = 0

    public init(id: PersonID, name: String, world: FakeWorld, catalog: HostCatalog, origin: BuildHost.Origin = .person, steps: [String] = ["unpack", "rewrite", "shaders", "link", "sign"]) {
        self.id = id
        self.name = name
        self.origin = origin
        self.world = world
        self.catalog = catalog
        self.steps = steps
    }

    /// How many builds actually ran (a merged or cached request runs none).
    public var buildsRun: Int { queuedBuilds }

    /// Sends the catalog to the people allowed to use the host and goes online. A game's images
    /// are drawn from its name, so samples can name their digests.
    public func publish(to people: [PersonID]) async throws(Reason) {
        for game in catalog.games {
            if !game.covers.isEmpty { _ = await world.put(FakeSamples.coverArt(of: game)) }
            if game.banner != nil { _ = await world.put(FakeSamples.bannerArt(of: game)) }
        }
        try await world.send(catalog, from: id, to: people)
        try await publishStatus()
    }

    /// Builds with another engine commit from now on; `publish(to:)` tells the host's people, with
    /// what the next builds make again when `remaking` says it.
    public func moveEngine(to commit: String, remaking remade: Set<ChunkRole>? = nil) {
        catalog.engineCommit = commit
        for index in catalog.games.indices {
            catalog.games[index].next = remade.map { remade in
                finished.filter { $0.manifest.title == catalog.games[index].title }.map { manifest, artifact in
                    NextBuild(after: artifact, platform: manifest.target.platform, sources: Set([manifest.base] + manifest.dlc + [manifest.update].compactMap(\.self)), remade: remade)
                }
            }
        }
    }

    /// Holds new jobs until `release()`, to watch a build in progress.
    public func hold(_ holds: Bool) {
        holdsJobs = holds
    }

    /// Makes the next build fail at `step`.
    /// Says that the jobs held by `hold` wait for this reason; nil says they no longer do.
    public func pause(for reason: Reason?) async throws(Reason) {
        paused = reason
        try await publishStatus()
    }

    public func fail(at step: String, _ reason: Reason) {
        failure = (step, reason)
    }

    /// Makes pipeline archives fail from now on (nil makes them again).
    public func failPipelines(_ reason: Reason?) {
        pipelineFailure = reason
    }

    public func release() async throws(Reason) {
        holdsJobs = false
        let held = waiting
        waiting = []
        for key in held {
            try await run(key)
        }
    }

    func receive(_ request: BuildRequest, from person: PersonID) async throws(Reason) {
        let key = FakeDigest.of(try request.manifest.canonicalBytes())
        devices[request.id] = request.device
        if let artifact = built[key] {
            try await world.send(BuildFinished(request: request.id, result: .built(artifact)), from: id, to: [person])
            try await sendPipeline(for: request.id, to: person, artifact: artifact)
            return
        }
        if jobs[key] != nil {
            jobs[key]?.requesters[request.id] = person
            try await world.send(BuildAccepted(request: request.id, job: jobs[key]!.id, steps: plannedSteps, joinedRunningJob: true), from: id, to: [person])
            try await publishStatus()
            return
        }
        let job = Job(id: .random(), manifest: request.manifest, requesters: [request.id: person])
        jobs[key] = job
        try await world.send(BuildAccepted(request: request.id, job: job.id, steps: plannedSteps), from: id, to: [person])
        if holdsJobs {
            waiting.append(key)
            try await publishStatus()
        } else {
            try await run(key)
        }
    }

    func cancel(_ request: BuildRequestID) {
        for (key, job) in jobs where job.requesters[request] != nil {
            jobs[key]?.requesters[request] = nil
            if jobs[key]?.requesters.isEmpty == true {
                jobs[key] = nil
                waiting.removeAll { $0 == key }
            }
        }
    }

    private var plannedSteps: [BuildStep] {
        steps.map { BuildStep(name: $0, reused: false, rerunReason: "new manifest") }
    }

    private func run(_ key: Digest) async throws(Reason) {
        guard let job = jobs[key] else { return }
        queuedBuilds += 1
        let gameData = Chunk(role: .gameData, digest: await world.put(Data("data:\(job.manifest.base)/\(job.manifest.update?.rawValue ?? "-")".utf8)), size: 4096)
        for (index, step) in steps.enumerated() {
            let progress = BuildProgress(job: job.id, requests: Array(job.requesters.keys), step: BuildStep(name: step, reused: false, rerunReason: "new manifest"), stepIndex: index, stepCount: steps.count, elapsed: .seconds(index))
            try await publishStatus(jobs: [progress])
            if let failure, failure.step == step {
                self.failure = nil
                jobs[key] = nil
                try await sendToRequesters(of: job) { BuildFinished(request: $0, result: .failed(step: step, logTail: ["error: \(failure.reason.code)"], reason: failure.reason)) }
                try await publishStatus()
                return
            }
            if index == 0 {
                try await sendToRequesters(of: job) { BuildChunkReady(request: $0, chunk: gameData) }
            }
        }
        let artifact = await makeArtifact(for: job.manifest, key: key, gameData: gameData)
        built[key] = artifact
        finished.append((job.manifest, artifact))
        let finished = jobs.removeValue(forKey: key) ?? job
        try await sendToRequesters(of: finished) { BuildFinished(request: $0, result: .built(artifact)) }
        try await publishStatus()
        for (request, person) in finished.requesters {
            try await sendPipeline(for: request, to: person, artifact: artifact)
        }
    }

    private func sendPipeline(for request: BuildRequestID, to person: PersonID, artifact: ArtifactManifest) async throws(Reason) {
        guard let architecture = devices[request]?.gpuArchitecture, let library = artifact.chunks.first(where: { $0.role == .shaderLibrary }) else { return }
        if let pipelineFailure {
            try await world.send(PipelineFailed(request: request, reason: pipelineFailure), from: id, to: [person])
            return
        }
        let job = "\(library.digest)/\(architecture)"
        if archives[job] == nil {
            archives[job] = Chunk(role: .pipelines, digest: await world.put(Data("pipelines:\(job)".utf8)), size: 512, variant: architecture)
        }
        if let chunk = archives[job] {
            try await world.send(PipelineReady(request: request, chunk: chunk), from: id, to: [person])
        }
    }

    private func sendToRequesters<Kind: DataKind>(of job: Job, _ message: (BuildRequestID) -> Kind) async throws(Reason) {
        let current = jobs.values.first { $0.id == job.id } ?? job
        for (request, person) in current.requesters {
            try await world.send(message(request), from: id, to: [person])
        }
    }

    private func makeArtifact(for manifest: BuildManifest, key: Digest, gameData: Chunk) async -> ArtifactManifest {
        var chunks = [
            Chunk(role: .code, digest: await world.put(Data("code:\(key)".utf8)), size: 2048),
            Chunk(role: .shaderLibrary, digest: await world.put(Data("shaders:\(manifest.target.platform)/\(manifest.base)".utf8)), size: 1024),
            gameData,
        ]
        for dlc in manifest.dlc {
            chunks.append(Chunk(role: .dlc, digest: await world.put(Data("dlc:\(dlc)".utf8)), size: 256))
        }
        let gameBuild = GameBuildID("build-\(manifest.update?.rawValue ?? manifest.base.rawValue)")
        return ArtifactManifest(engine: manifest.engine, engineCommit: manifest.engineCommit, title: manifest.title, gameBuild: gameBuild, buildKey: key, chunks: chunks, signatureExpires: Date(timeIntervalSinceNow: 7 * 86_400))
    }

    private func publishStatus(jobs progress: [BuildProgress] = []) async throws(Reason) {
        let queue = waiting.enumerated().map { ahead, key in QueuedBuild(requests: Array(jobs[key]?.requesters.keys ?? [:].keys), ahead: ahead) }
        let status = HostStatus(engine: catalog.engine, engineCommit: catalog.engineCommit, targets: catalog.targets, freeBytes: 500_000_000_000, queued: waiting.count, jobs: progress, paused: paused, queue: queue)
        try await world.setStatus(status, of: DeviceID(id.rawValue), person: id)
    }
}
