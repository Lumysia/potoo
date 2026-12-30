import Foundation
import GRDB
import PotooInterface

extension GameInstaller {
    func makePreparation(_ title: TitleID, _ choice: PlayChoice) async throws(Reason) -> PreparationRecord {
        guard let catalog = await client.catalog(of: choice.host) else { throw choice.host.isPickedFiles ? .gameFileNeeded : .unknownHost }
        let build = try catalog.engine(for: choice, on: device, with: engines)
        guard let target = try catalog.engines.first(where: { $0.id == build.engine })?.traits.target(for: device) else { throw .noEngineForDevice }
        let manifest = BuildManifest(
            title: title, engine: build.engine, engineCommit: build.commit, target: target,
            base: choice.base, update: choice.update, dlc: choice.dlc, codeMods: codeMods(of: choice, for: build.engine).flatMap(\.files)
        )
        let records = (try? await transact { db in try InstallTables.records(db) }) ?? []
        let held = Set(records.flatMap { $0.builds.flatMap { digests(of: $0) } }).filter { folder.has($0) }
        var preparation = PreparationRecord(request: BuildRequest(manifest: manifest, device: device, heldChunks: held.sorted()), host: choice.host, choice: choice, contents: BuildContents(of: choice, in: catalog.games.first { $0.title == title }))
        preparation.expectedDownload = catalog.download(of: choice, on: device, with: engines, holding: held)
        return preparation
    }

    func follow(_ preparation: PreparationRecord) {
        let title = preparation.title
        preparations[title]?.task.cancel()
        board.begin(title, for: preparation.request.id)
        preparations[title] = Preparing(request: preparation.request.id, task: Task { [weak self] in
            await self?.run(preparation)
            await self?.preparationEnded(preparation)
        })
    }

    private func preparationEnded(_ preparation: PreparationRecord) {
        if preparations[preparation.title]?.request == preparation.request.id { preparations[preparation.title] = nil }
        ended.yield()
    }

    private func run(_ preparation: PreparationRecord) async {
        let title = preparation.title
        let request = preparation.request.id
        let line = "title=\(title.rawValue) request=\(request.rawValue)"
        log.note("\(line) phase=\(preparation.submitted ? "resumed" : "started") built=\(preparation.artifact != nil)")
        do throws(Reason) {
            if !preparation.submitted {
                try await client.submit(preparation.request, to: preparation.host, attachments: try await attachments(for: preparation.choice, engine: preparation.request.manifest.engine))
                try await commit(preparation) { $0.submitted = true }
                log.note("\(line) phase=submitted")
            }
            if let artifact = preparation.artifact {
                try await install(artifact, preparation)
                return
            }
            var standing: BuildStanding?
            var paused: Reason?
            for await update in client.updates(of: preparation.request, from: preparation.host) {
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
                    if preparation.inherited != nil { await collect() }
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

    func codeMods(of choice: PlayChoice) -> [ModSelection] {
        choice.mods.filter { workshopKinds[$0.kind]?.effect[device.deviceClass.platform].goesIntoBuild == true }
    }

    func codeMods(of choice: PlayChoice, for engine: EngineID) -> [ModSelection] {
        codeMods(of: choice).filter { mod in workshopKinds[mod.kind].map { engines[engine]?.uses($0) ?? false } ?? false }
    }

    private func attachments(for choice: PlayChoice, engine: EngineID) async throws(Reason) -> [URL] {
        var files: [URL] = []
        for mod in codeMods(of: choice, for: engine) {
            guard let workshop else { throw .modNotDownloaded }
            files += try await workshop.files(of: mod)
        }
        return files
    }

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
        guard takesDownloadedCode || !artifact.chunks(for: device).contains(where: { $0.role == .code }) else { throw .noEngineForDevice }
        let needed = artifact.uniqueChunks(for: device)
        let missing = needed.filter { !folder.has($0.digest) }
        let line = "title=\(title.rawValue) request=\(request.rawValue)"
        try await fetching(Errand(.prepare, title: title, request: request), missing: missing, from: preparation.host, layout: layoutBytes(of: artifact)) { () async throws(Reason) in
            try await download(missing, of: needed, for: preparation)
            board.show(.placing, of: title, for: request)
            let placing = ContinuousClock.now
            let build = InstallRecord.Build(request: request, host: preparation.host, artifact: artifact, choice: preparation.choice, contents: preparation.contents)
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
            self.board.end(title, for: request)
        }
        board.changed(title)
        if reason.code == Reason.engineVersionNotOffered.code {
            Task { [weak self] in await self?.recheck(title) }
        }
    }
}

private extension BuildStanding {
    func logged(after last: BuildStanding?) -> String? {
        switch (self, last) {
        case (.queued(let ahead, _), .queued(let before, _)) where ahead == before: nil
        case (.queued(let ahead, _), _): "phase=queued ahead=\(ahead)"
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
