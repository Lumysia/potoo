import Foundation
import GRDB
import PotooInterface
import Synchronization

extension GameInstaller {
    func makePreparation(_ title: TitleID, _ choice: PlayChoice) async throws(Reason) -> PreparationRecord {
        guard let catalog = await client.catalog(of: choice.host) else { throw .unknownHost }
        let manifest = BuildManifest(
            title: title, engine: catalog.engine, engineCommit: catalog.engineCommit,
            target: BuildTarget(platform: device.deviceClass.platform, minimumOS: minimumOS),
            base: choice.base, update: choice.update, dlc: choice.dlc, codeMods: codeMods(of: choice).flatMap(\.files)
        )
        let records = (try? await transact { db in try InstallTables.records(db) }) ?? []
        let held = Set(records.flatMap { $0.builds.flatMap { digests(of: $0) } }).filter { folder.has($0) }
        return PreparationRecord(request: BuildRequest(manifest: manifest, device: device, heldChunks: held.sorted()), host: choice.host, choice: choice)
    }

    /// Starts or resumes the work for a stored preparation; called inside a turn.
    func follow(_ preparation: PreparationRecord) {
        let title = preparation.title
        preparations[title]?.cancel()
        phases[title] = Phase(owner: preparation.request.id, preparation: .building(nil))
        preparations[title] = Task { [weak self] in await self?.run(preparation) }
    }

    private func run(_ preparation: PreparationRecord) async {
        let title = preparation.title
        let request = preparation.request.id
        let line = "title=\(title.rawValue) request=\(request.rawValue)"
        log.note("\(line) phase=\(preparation.submitted ? "resumed" : "started") built=\(preparation.artifact != nil)")
        do throws(Reason) {
            if !preparation.submitted {
                try await client.submit(preparation.request, to: preparation.host, attachments: try await attachments(for: preparation.choice))
                try await commit(preparation) { $0.submitted = true }
                log.note("\(line) phase=submitted")
            }
            if let artifact = preparation.artifact {
                try await install(artifact, preparation)
                return
            }
            var standing: BuildStanding?
            var paused: Reason?
            for await update in client.updates(of: request) {
                try Task.checkCancellation(or: .cancelled)
                switch update {
                case .accepted:
                    log.note("\(line) phase=accepted")
                case .standing(let now):
                    if let phase = now.logged(after: standing) { log.note("\(line) \(phase)") }
                    standing = now
                    setPhase(title, request, .building(standing, paused: paused))
                case .paused(let reason):
                    log.note("\(line) phase=\(reason.map { "paused reason=\($0.logged)" } ?? "unpaused")")
                    paused = reason
                    setPhase(title, request, .building(standing, paused: paused))
                case .chunkReady:
                    break
                case .finished(.failed(let step, _, let reason)):
                    throw reason.with(["step": step])
                case .finished(.built(let artifact)):
                    log.note("\(line) phase=built chunks=\(artifact.uniqueChunks(for: device).count)")
                    try await commit(preparation) { $0.artifact = artifact }
                    try await install(artifact, preparation)
                    return
                }
            }
            throw Reason.cancelled
        } catch {
            guard !Task.isCancelled else {
                log.note("\(line) phase=stopped")
                return
            }
            log.problem("\(line) phase=failed reason=\(error.logged)")
            await failPreparation(preparation, error)
        }
    }

    /// The mods of a choice that go into the build; the others are laid over the game at launch.
    func codeMods(of choice: PlayChoice) -> [ModSelection] {
        choice.mods.filter { workshopKinds[$0.kind]?.effect[device.deviceClass.platform] == .build }
    }

    private func attachments(for choice: PlayChoice) async throws(Reason) -> [URL] {
        var files: [URL] = []
        for mod in codeMods(of: choice) {
            guard let workshop else { throw .modNotDownloaded }
            files += try await workshop.files(of: mod)
        }
        return files
    }

    /// Changes a stored preparation in its game's turn, only while it is still the game's
    /// preparation; otherwise the work it belongs to was superseded and stops.
    private func commit(_ preparation: PreparationRecord, _ change: @escaping @Sendable (inout PreparationRecord) -> Void) async throws(Reason) {
        let title = preparation.title
        let request = preparation.request.id
        try await turn(title) { () async throws(Reason) in
            try await self.write { db in
                guard var stored = try InstallTables.preparation(title, db), stored.request.id == request, stored.isRunning else { throw Reason.cancelled }
                change(&stored)
                try InstallTables.save(stored, db)
            }
        }
    }

    private func install(_ artifact: ArtifactManifest, _ preparation: PreparationRecord) async throws(Reason) {
        let title = preparation.title
        let request = preparation.request.id
        if let expires = artifact.signatureExpires, expires < now().addingTimeInterval(Self.signatureMargin) {
            throw Reason.signatureExpired.with(["expires": ISO8601DateFormatter().string(from: expires)])
        }
        let chunks = artifact.uniqueChunks(for: device)
        let missing = chunks.filter { !folder.has($0.digest) }
        let key = request.rawValue
        let line = "title=\(title.rawValue) request=\(request.rawValue)"
        try await admit(key, missing: missing, from: preparation.host, layout: layoutBytes(of: artifact))
        defer { release(key) }
        log.note("\(line) phase=downloading chunks=\(missing.count) bytes=\(missing.reduce(0) { $0 + $1.size }) held=\(chunks.count - missing.count)")
        downloads[title] = DownloadProgress(
            reusedLocally: chunks.filter { folder.has($0.digest) }.reduce(0) { $0 + $1.size },
            chunks: Dictionary(uniqueKeysWithValues: missing.map { ($0.digest, TransferProgress(toDownload: $0.size)) }),
            startedAt: now()
        )
        keepPublishingRates()
        setPhase(title, request, .downloadable)
        publishProgress(title)
        for chunk in missing {
            try await obtain(chunk, from: preparation.host, for: request)
            try Task.checkCancellation(or: .cancelled)
        }
        setPhase(title, request, .placing)
        let placing = ContinuousClock.now
        let build = InstallRecord.Build(request: request, host: preparation.host, artifact: artifact)
        try await place(build)
        log.note("\(line) phase=placed ms=\((ContinuousClock.now - placing).milliseconds)")
        try Task.checkCancellation(or: .cancelled)
        try await switchTo(build)
        log.note("\(line) phase=switched")
    }

    private func switchTo(_ build: InstallRecord.Build) async throws(Reason) {
        let title = build.artifact.title
        try await turn(title) { () async throws(Reason) in
            try await self.write { db in
                guard try InstallTables.preparation(title, db)?.request.id == build.request else { throw Reason.cancelled }
                var record = try InstallTables.recordOrEmpty(title, db)
                if !record.awaitingFirstLaunch, let current = record.current {
                    record.fallback = current
                }
                record.current = build
                record.awaitingFirstLaunch = true
                record.rolledBack = nil
                record.pendingRollback = nil
                try InstallTables.save(record, db)
                try InstallTables.deletePreparation(title, db)
            }
            self.preparations[title] = nil
            self.rollbacks.removeValue(forKey: title)?.cancel()
            self.clearPhase(title, build.request)
        }
        hub.send(title)
        pumpHeld()
        await joinArchives()
    }

    private func failPreparation(_ preparation: PreparationRecord, _ reason: Reason) async {
        let title = preparation.title
        let request = preparation.request.id
        try? await turn(title) { () async throws(Reason) in
            let failed = try await self.transact { db -> Bool in
                guard var stored = try InstallTables.preparation(title, db), stored.request.id == request else { return false }
                stored.failure = reason
                try InstallTables.save(stored, db)
                return true
            }
            guard failed else { return }
            self.preparations[title] = nil
            self.clearPhase(title, request)
        }
        hub.send(title)
    }

    func setPhase(_ title: TitleID, _ owner: BuildRequestID, _ preparation: InstallState.Preparation) {
        guard phases[title]?.owner == owner else { return }
        phases[title] = Phase(owner: owner, preparation: preparation)
        hub.send(title)
    }

    func clearPhase(_ title: TitleID, _ owner: BuildRequestID) {
        guard phases[title]?.owner == owner else { return }
        phases[title] = nil
        downloads[title] = nil
        hub.send(title)
    }

    /// Has the rate of every running download fall or rise once a second, so a download that went
    /// quiet shows it without waiting for the next report.
    func keepPublishingRates() {
        guard rateTicker == nil else { return }
        rateTicker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, await self.republishRates() else { return }
            }
        }
    }

    private func republishRates() -> Bool {
        let moment = now()
        for (title, download) in downloads {
            guard case .downloading(let shown)? = phases[title]?.preparation, let owner = phases[title]?.owner else { continue }
            let current = download.total(at: moment)
            if current != shown { setPhase(title, owner, .downloading(current)) }
        }
        guard !downloads.isEmpty else {
            rateTicker = nil
            return false
        }
        return true
    }

    func publishProgress(_ title: TitleID) {
        guard let download = downloads[title], let owner = phases[title]?.owner else { return }
        setPhase(title, owner, .downloading(download.total(at: now())))
    }
}

private extension BuildStanding {
    /// How the log names it, nil when only the count inside a step moved.
    func logged(after last: BuildStanding?) -> String? {
        switch (self, last) {
        case (.queued(let ahead), _): "phase=queued ahead=\(ahead)"
        case (.running(let now), .running(let before)) where now.stepIndex == before.stepIndex: nil
        case (.running(let now), _): "phase=building step=\(now.stepIndex + 1) of=\(now.stepCount)"
        }
    }
}

/// A download's progress: bytes already on the device, and each missing chunk's transfer, which
/// itself may reuse pieces found locally.
struct DownloadProgress: Sendable {
    var reusedLocally: Int64
    var chunks: [Digest: TransferProgress]
    private var reported: Set<Digest> = []
    private var rate = TransferRate()

    init(reusedLocally: Int64, chunks: [Digest: TransferProgress], startedAt now: Date) {
        self.reusedLocally = reusedLocally
        self.chunks = chunks
        rate.moved(0, at: now)
    }

    /// Takes a chunk's newer progress; reports arrive out of order, so a smaller one is ignored.
    /// A chunk's first report after it started or waited holds the bytes its partial file already
    /// had, which are in the total but didn't arrive now, so the rate doesn't count them.
    mutating func update(_ digest: Digest, _ progress: TransferProgress, at now: Date) -> Bool {
        guard let known = chunks[digest],
              progress.reused + progress.downloaded > known.reused + known.downloaded
              || progress.reused + progress.downloaded == known.reused + known.downloaded && progress != known
        else { return false }
        let found = reported.insert(digest).inserted || known.waiting != nil
        rate.moved(found ? 0 : progress.downloaded - known.downloaded, at: now)
        chunks[digest] = progress
        return true
    }

    func total(at now: Date) -> TransferProgress {
        let sum = chunks.values.reduce(TransferProgress(reused: reusedLocally, toDownload: 0)) { sum, part in
            TransferProgress(
                reused: sum.reused + part.reused,
                downloaded: sum.downloaded + part.downloaded,
                toDownload: sum.toDownload + part.toDownload,
                waiting: [sum.waiting, part.waiting].compactMap { $0 }.min { $0.since < $1.since }
            )
        }
        return TransferProgress(reused: sum.reused, downloaded: sum.downloaded, toDownload: sum.toDownload, waiting: sum.waiting, bytesPerSecond: sum.waiting == nil ? rate.bytesPerSecond(at: now) : nil)
    }
}

extension Task where Success == Never, Failure == Never {
    static func checkCancellation(or reason: Reason) throws(Reason) {
        if isCancelled { throw reason }
    }
}
