import Foundation
import GRDB
import PotooInterface

extension GameInstaller {
    /// Runs only where the installer itself ends nothing a session uses. If files were added while
    /// it read the records, it reads them again.
    func collect() async {
        while true {
            let epoch = await chunks.epoch
            let inUse = await engines.buildsInUse()
            guard let (records, preparations, retired) = try? await transact({ db in
                (try InstallTables.records(db), try InstallTables.preparations(db), try InstallTables.retired(db))
            }) else { return }
            var protected = InstallFolder.Protected()
            for build in records.flatMap(\.builds) + retired.filter({ inUse.contains($0.request) }) {
                protected.digests.formUnion(digests(of: build))
                protected.requests.insert(build.request)
            }
            for preparation in preparations {
                protected.digests.formUnion(preparation.digests(for: device))
                protected.requests.insert(preparation.request.id)
            }
            guard await chunks.collect(keeping: protected, asOf: epoch) else { continue }
            let gone = retired.map(\.request).filter { !inUse.contains($0) }
            try? await write { db in
                for request in gone { try InstallTables.deleteRetired(request, db) }
            }
            return
        }
    }

    func shareChunks() async {
        guard let records = try? await transact({ db in try InstallTables.records(db) }) else { return }
        await chunks.shareWithThisMac(records.flatMap(\.builds))
        await relink()
    }

    func relink() async {
        guard let records = try? await transact({ db in try InstallTables.records(db) }) else { return }
        let inUse = await engines.buildsInUse()
        for build in records.flatMap(\.builds) where !inUse.contains(build.request) && isWhole(build) {
            let kept = folder.installed(build, on: device)
            guard let runtime = try? engines.runtime(for: kept), await !runtime.sharesStore(kept) else { continue }
            do throws(Reason) {
                try await chunks.place(build)
                log.note("request=\(build.request.rawValue) phase=relinked")
            } catch {
                log.problem("request=\(build.request.rawValue) phase=relink-failed reason=\(error.logged)")
            }
        }
    }

    func startRestore(_ title: TitleID) {
        guard restores[title] == nil else { return }
        board.dropFailure(of: title)
        restores[title] = Task { [weak self] in
            await self?.retrying(title, "restore") { () async throws(Reason) in
                guard let self else { return }
                try await self.restore(title, checkingStore: false)
            }
            await self?.restoreEnded(title)
        }
    }

    private func restoreEnded(_ title: TitleID) {
        restores[title] = nil
        board.changed(title)
        ended.yield()
    }

    func startRollback(_ title: TitleID) {
        guard rollbacks[title] == nil else { return }
        rollbacks[title] = Task { [weak self] in
            await self?.retrying(title, "rollback") { () async throws(Reason) in
                guard let self else { return }
                try await self.completeRollback(title)
            }
            await self?.rollbackEnded(title)
        }
    }

    private func completeRollback(_ title: TitleID) async throws(Reason) {
        let stored = try await transact { db in try InstallTables.record(title, db) }
        guard let stored, stored.pendingRollback != nil, let fallback = stored.fallback else { return }
        if !isWhole(fallback) {
            try await restoreBuild(fallback, checkingStore: false)
        }
        let effects = try await turn(title) { () async throws(Reason) -> Effects in
            let done = try await self.transact { db -> Bool in
                var record = try InstallTables.recordOrEmpty(title, db)
                guard let reason = record.pendingRollback, record.fallback == fallback else { return false }
                record.rollBack(recording: reason)
                try InstallTables.save(record, db)
                return true
            }
            return Effects(collect: done)
        }
        await apply(effects, to: title)
    }

    private func rollbackEnded(_ title: TitleID) {
        rollbacks[title] = nil
        board.changed(title)
        ended.yield()
    }

    private func retrying(_ title: TitleID, _ work: String, _ attempt: () async throws(Reason) -> Void) async {
        var delay = Duration.seconds(1)
        while !Task.isCancelled {
            do throws(Reason) {
                try await attempt()
                board.dropFailure(of: title)
                log.note("title=\(title.rawValue) phase=\(work)-done")
                return
            } catch {
                guard !Task.isCancelled else { return }
                log.problem("title=\(title.rawValue) phase=\(work)-failed reason=\(error.logged) retry-s=\(delay.components.seconds)")
                board.fail(title, error)
            }
            try? await Task.sleep(for: delay)
            delay = min(delay * 2, .seconds(600))
        }
    }

    func restore(_ title: TitleID, checkingStore: Bool) async throws(Reason) {
        let record = try await transact { db in try InstallTables.record(title, db) }
        guard let record else { throw .notInstalled }
        let inUse = await engines.buildsInUse()
        if checkingStore, record.builds.contains(where: { inUse.contains($0.request) }) {
            throw .busy
        }
        for build in record.builds where !inUse.contains(build.request) {
            try await restoreBuild(build, checkingStore: checkingStore)
        }
        board.changed(title)
    }

    /// Names what the game already has to the client first, since the player whose request this is
    /// may not have fetched it.
    func fetching(_ errand: Errand, missing: [Chunk], from host: PersonRef, layout: Int64, _ work: () async throws(Reason) -> Void) async throws(Reason) {
        if !missing.isEmpty {
            let builds = try await transact { db in try InstallTables.record(errand.title, db)?.builds ?? [] }
            for chunk in Set(builds.flatMap { $0.chunks(for: device) }) where folder.has(chunk.digest) {
                await client.hold(chunk, of: errand.request, at: folder.chunk(chunk.digest))
            }
        }
        try await chunks.holding(errand, missing: missing, from: host, layout: layout, work)
    }

    /// The folder may hold a damaged copy, so the build is laid out afresh.
    func restoreBuild(_ build: InstallRecord.Build, checkingStore: Bool) async throws(Reason) {
        let needed = build.chunks(for: device)
        if checkingStore {
            for chunk in needed where folder.has(chunk.digest) {
                guard try await !client.verify(chunk, of: build.request, at: folder.chunk(chunk.digest)) else { continue }
                folder.remove(chunk.digest)
            }
        }
        let missing = needed.filter { !folder.has($0.digest) }
        try await fetching(Errand(.restore, title: build.artifact.title, request: build.request), missing: missing, from: build.host, layout: layoutBytes(of: build.artifact)) { () async throws(Reason) in
            for chunk in missing {
                try await chunks.obtain(chunk, from: build.host, for: build.request)
            }
            try await chunks.place(build)
        }
    }
}
