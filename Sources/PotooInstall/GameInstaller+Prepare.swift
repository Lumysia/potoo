import Foundation
import GRDB
import PotooInterface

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
        board.begin(title, for: preparation.request.id)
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
                    board.show(.building(standing, paused: paused), of: title, for: request)
                case .paused(let reason):
                    log.note("\(line) phase=\(reason.map { "paused reason=\($0.logged)" } ?? "unpaused")")
                    paused = reason
                    board.show(.building(standing, paused: paused), of: title, for: request)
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
        let needed = artifact.uniqueChunks(for: device)
        let missing = needed.filter { !folder.has($0.digest) }
        let key = request.rawValue
        let line = "title=\(title.rawValue) request=\(request.rawValue)"
        try await chunks.holding(key, missing: missing, from: preparation.host, layout: layoutBytes(of: artifact)) { () async throws(Reason) in
            try await download(missing, of: needed, for: preparation)
            board.show(.placing, of: title, for: request)
            let placing = ContinuousClock.now
            let build = InstallRecord.Build(request: request, host: preparation.host, artifact: artifact)
            try await chunks.place(build)
            log.note("\(line) phase=placed ms=\((ContinuousClock.now - placing).milliseconds)")
            try Task.checkCancellation(or: .cancelled)
            try await switchTo(build)
            log.note("\(line) phase=switched")
        }
    }

    private func download(_ missing: [Chunk], of needed: [Chunk], for preparation: PreparationRecord) async throws(Reason) {
        let title = preparation.title
        let request = preparation.request.id
        log.note("title=\(title.rawValue) request=\(request.rawValue) phase=downloading chunks=\(missing.count) bytes=\(missing.reduce(0) { $0 + $1.size }) held=\(needed.count - missing.count)")
        let started = now()
        let download = DownloadProgress(
            reusedLocally: needed.filter { folder.has($0.digest) }.reduce(0) { $0 + $1.size },
            chunks: Dictionary(uniqueKeysWithValues: missing.map { ($0.digest, TransferProgress(toDownload: $0.size)) }),
            startedAt: started
        )
        board.show(.downloadable, of: title, for: request)
        board.startDownload(of: title, for: request, download, at: started)
        let rates = Task { [board, now] in
            while (try? await Task.sleep(for: .seconds(1))) != nil {
                board.refreshRate(of: title, for: request, at: now())
            }
        }
        defer { rates.cancel() }
        for chunk in missing {
            try await chunks.obtain(chunk, from: preparation.host, for: request)
            try Task.checkCancellation(or: .cancelled)
        }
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
            self.board.end(title, for: build.request)
        }
        board.changed(title)
        reportHeld()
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
            self.board.end(title, for: request)
        }
        board.changed(title)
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

extension Task where Success == Never, Failure == Never {
    static func checkCancellation(or reason: Reason) throws(Reason) {
        if isCancelled { throw reason }
    }
}
