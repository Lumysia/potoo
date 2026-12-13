import Foundation
import GRDB
import PotooInterface
import Synchronization

extension GameInstaller {
    /// Starts a new request from the library's current play choice, replacing any under way.
    func begin(_ title: TitleID) async {
        tasks.removeValue(forKey: title)?.cancel()
        let previous = try? await database.read { db in try InstallTables.preparation(title, db) }
        if let previous, previous.failure == nil {
            try? await client.cancel(previous.request.id)
        }
        do throws(Reason) {
            let (preparation, choice) = try await makePreparation(title)
            try await write { db in
                try InstallTables.save(preparation, db)
                try InstallTables.setCursor(choice, for: title, db)
                if var record = try InstallTables.record(title, db), record.rolledBack != nil {
                    record.rolledBack = nil
                    try InstallTables.save(record, db)
                }
            }
            run(preparation)
        } catch {
            await fail(title, error)
        }
    }

    func run(_ preparation: PreparationRecord) {
        let title = preparation.title
        tasks[title]?.cancel()
        setPhase(title, .building(nil))
        tasks[title] = Task { await self.follow(preparation) }
    }

    func choiceChanged(_ title: TitleID) async {
        guard await wants(title) else { return }
        let cursor = try? await database.read { db in try InstallTables.cursor(title, db) }
        guard await library.choice(for: title) != cursor else { return }
        await begin(title)
    }

    func wants(_ title: TitleID) async -> Bool {
        let intents = (try? await database.read { db in try InstallTables.intents(db) }) ?? []
        return intents.contains { $0.device == device.id && $0.title == title && $0.wanted }
    }

    /// Games this device should have but neither has nor is preparing.
    func wantedButMissing() async -> [TitleID] {
        let stored = try? await database.read { db in
            (try InstallTables.intents(db), try InstallTables.records(db), try InstallTables.preparations(db))
        }
        guard let (intents, records, preparations) = stored else { return [] }
        let present = Set(records.map(\.title) + preparations.map(\.title))
        return intents.filter { $0.device == device.id && $0.wanted && !present.contains($0.title) }.map(\.title).sorted()
    }

    private func makePreparation(_ title: TitleID) async throws(Reason) -> (PreparationRecord, PlayChoice) {
        guard let choice = await library.choice(for: title) else { throw .noPlayChoice }
        guard let catalog = await client.catalog(of: choice.host) else { throw .unknownHost }
        let codeMods = choice.mods.filter { workshopKinds[$0.kind]?.effect[device.deviceClass.platform] == .build }
        let manifest = BuildManifest(
            title: title, engine: catalog.engine, engineCommit: catalog.engineCommit,
            target: BuildTarget(platform: device.deviceClass.platform, minimumOS: minimumOS),
            base: choice.base, update: choice.update, dlc: choice.dlc, codeMods: codeMods.flatMap(\.files)
        )
        let held = (try? await database.read { db in try InstallTables.records(db) })?.flatMap { $0.builds.flatMap { $0.artifact.chunks.map(\.digest) } } ?? []
        let request = BuildRequest(manifest: manifest, device: device, heldChunks: Array(Set(held)).sorted())
        return (PreparationRecord(request: request, host: choice.host, submitted: false), choice)
    }

    private func attachments(for preparation: PreparationRecord) async throws(Reason) -> [URL] {
        guard let choice = try await read({ db in try InstallTables.cursor(preparation.title, db) }) else { return [] }
        var files: [URL] = []
        for mod in choice.mods where workshopKinds[mod.kind]?.effect[device.deviceClass.platform] == .build {
            guard let workshop else { throw .modNotDownloaded }
            files += try await workshop.files(of: mod)
        }
        return files
    }

    private func follow(_ preparation: PreparationRecord) async {
        var preparation = preparation
        let title = preparation.title
        do throws(Reason) {
            if !preparation.submitted {
                try await client.submit(preparation.request, to: preparation.host, attachments: try await attachments(for: preparation))
                preparation.submitted = true
                try await save(preparation)
            }
            if let artifact = preparation.artifact {
                try await install(artifact, preparation)
                return
            }
            for await update in client.updates(of: preparation.request.id) {
                guard !Task.isCancelled else { return }
                switch update {
                case .accepted:
                    setPhase(title, .building(nil))
                case .progress(let progress):
                    setPhase(title, .building(progress))
                case .chunkReady:
                    break
                case .finished(.failed(let step, _, let reason)):
                    throw reason.with(["step": step])
                case .finished(.built(let artifact)):
                    preparation.artifact = artifact
                    try await save(preparation)
                    try await install(artifact, preparation)
                    return
                }
            }
            if !Task.isCancelled {
                throw Reason.cancelled
            }
        } catch {
            guard !Task.isCancelled else { return }
            await fail(title, error)
        }
    }

    private func save(_ preparation: PreparationRecord) async throws(Reason) {
        try await write { db in
            guard try InstallTables.preparation(preparation.title, db)?.request.id == preparation.request.id else { throw Reason.cancelled }
            try InstallTables.save(preparation, db)
        }
    }

    private func install(_ artifact: ArtifactManifest, _ preparation: PreparationRecord) async throws(Reason) {
        let title = preparation.title
        if let expires = artifact.signatureExpires, expires < now().addingTimeInterval(Self.signatureMargin) {
            throw Reason.signatureExpired.with(["expires": ISO8601DateFormatter().string(from: expires)])
        }
        let chunks = Array(Set(artifact.chunks(for: device))).sorted { $0.digest < $1.digest }
        let missing = chunks.filter { !folder.has($0.digest) }
        let reused = chunks.filter { folder.has($0.digest) }.reduce(Int64(0)) { $0 + $1.size }
        try await checkSpace(for: missing, layout: layoutBytes(of: artifact))
        setPhase(title, .downloadable)
        downloads[title] = DownloadProgress(reusedLocally: reused, chunks: Dictionary(uniqueKeysWithValues: missing.map { ($0.digest, TransferProgress(toDownload: $0.size)) }))
        publishProgress(title)
        for chunk in missing {
            try await fetch(chunk, of: preparation.request.id, for: title)
        }
        try Task.checkCancellation(or: .cancelled)
        setPhase(title, .placing)
        try await place(artifact, request: preparation.request.id)
        try Task.checkCancellation(or: .cancelled)
        try await switchTo(InstallRecord.Build(request: preparation.request.id, host: preparation.host, artifact: artifact))
    }

    /// Has the engine runtime lay a build out in a staging folder, then moves it into place.
    func place(_ artifact: ArtifactManifest, request: BuildRequestID) async throws(Reason) {
        let placing = InstalledBuild(
            request: request,
            artifact: artifact,
            files: Dictionary(artifact.chunks(for: device).map { ($0.digest, folder.chunk($0.digest)) }, uniquingKeysWith: { first, _ in first }),
            folder: folder.placing(request)
        )
        folder.removeBuild(request)
        try await engines.runtime(for: placing).place(placing)
        try folder.keepBuild(request)
    }

    func fetch(_ chunk: Chunk, of request: BuildRequestID, for title: TitleID) async throws(Reason) {
        let destination = folder.download(chunk.digest)
        let latest = LatestProgress()
        try await client.fetch(chunk, of: request, to: destination) { [weak self] progress in
            latest.set(progress)
            Task { await self?.progressed(title, chunk.digest, progress) }
        }
        if let final = latest.value {
            progressed(title, chunk.digest, final)
        }
        guard try await client.verify(chunk, at: destination) else {
            folder.removeDownload(chunk.digest)
            throw .damagedFile
        }
        try folder.keep(chunk.digest)
    }

    private func progressed(_ title: TitleID, _ digest: Digest, _ progress: TransferProgress) {
        guard downloads[title]?.update(digest, progress) == true else { return }
        publishProgress(title)
    }

    private func publishProgress(_ title: TitleID) {
        guard let download = downloads[title] else { return }
        setPhase(title, .downloading(download.total))
    }

    private func switchTo(_ build: InstallRecord.Build) async throws(Reason) {
        let title = build.artifact.title
        try await write { db in
            guard try InstallTables.preparation(title, db)?.request.id == build.request else { throw Reason.cancelled }
            var record = try InstallTables.record(title, db) ?? InstallRecord(title: title, awaitingFirstLaunch: false)
            let dropped = record.builds
            if !record.awaitingFirstLaunch, let current = record.current {
                record.fallback = current
            }
            record.current = build
            record.awaitingFirstLaunch = true
            record.rolledBack = nil
            try InstallTables.save(record, db)
            try InstallTables.deletePreparation(title, db)
            try InstallTables.markHeldChanged(Set(dropped.map(\.host) + [build.host]), db)
        }
        tasks[title] = nil
        clearPhase(title)
        pumpHeld()
    }

    func fail(_ title: TitleID, _ reason: Reason) async {
        tasks[title] = nil
        downloads[title] = nil
        phases[title] = nil
        try? await database.write { db in
            guard var preparation = try InstallTables.preparation(title, db) else { return }
            preparation.failure = reason
            try InstallTables.save(preparation, db)
        }
        if (try? await database.read({ db in try InstallTables.preparation(title, db) })) == nil {
            phases[title] = .failed(reason)
        }
        hub.send(title)
    }

    func setPhase(_ title: TitleID, _ phase: InstallState.Preparation) {
        phases[title] = phase
        hub.send(title)
    }

    func clearPhase(_ title: TitleID) {
        phases[title] = nil
        downloads[title] = nil
        hub.send(title)
    }
}

/// The newest progress a fetch reported, read once the fetch returns so the last report is
/// never lost to a late task.
final class LatestProgress: Sendable {
    private let latest = Mutex<TransferProgress?>(nil)

    func set(_ progress: TransferProgress) {
        latest.withLock { $0 = progress }
    }

    var value: TransferProgress? {
        latest.withLock { $0 }
    }
}

/// A download's progress: bytes already on the device, and each missing chunk's transfer, which
/// itself may reuse pieces found locally.
struct DownloadProgress: Sendable {
    var reusedLocally: Int64
    var chunks: [Digest: TransferProgress]

    /// Takes a chunk's newer progress; reports arrive out of order, so a smaller one is ignored.
    mutating func update(_ digest: Digest, _ progress: TransferProgress) -> Bool {
        guard let known = chunks[digest], progress.reused + progress.downloaded >= known.reused + known.downloaded else { return false }
        chunks[digest] = progress
        return true
    }

    var total: TransferProgress {
        chunks.values.reduce(TransferProgress(reused: reusedLocally, toDownload: 0)) { sum, part in
            TransferProgress(reused: sum.reused + part.reused, downloaded: sum.downloaded + part.downloaded, toDownload: sum.toDownload + part.toDownload)
        }
    }
}

extension Task where Success == Never, Failure == Never {
    static func checkCancellation(or reason: Reason) throws(Reason) {
        if isCancelled { throw reason }
    }
}
