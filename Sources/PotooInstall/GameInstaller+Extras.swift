import Foundation
import GRDB
import PotooInterface

extension GameInstaller {
    /// Keeps an archive the host sent for one of this device's requests until it joined that
    /// build. The stream replays after a restart, so an archive the build already joined is
    /// not kept again.
    func archiveArrived(_ chunk: Chunk, for request: BuildRequestID) async {
        guard chunk.variant == nil || chunk.variant == device.gpuArchitecture else { return }
        let kept = try? await transact { db -> Bool in
            let joined = try InstallTables.records(db).contains { record in
                [record.current, record.fallback].contains { $0?.request == request && $0?.extras.contains(chunk) == true }
            }
            if !joined { try InstallTables.storeArchive(chunk, for: request, db) }
            return !joined
        }
        guard kept == true else { return }
        await joinArchives()
    }

    /// Adds each waiting archive to its installed build without a switch: fetched within the
    /// space check, then the build is laid out again with it and recorded so, but only while no
    /// session runs it; otherwise at the next cleanup point. An archive for a request that is
    /// neither installed nor being prepared is dropped, and one that can't be fetched waits.
    func joinArchives() async {
        await joining.run { await joinWaitingArchives() }
    }

    private func joinWaitingArchives() async {
        guard let (archives, records, preparations) = try? await transact({ db in
            (try InstallTables.archives(db), try InstallTables.records(db), try InstallTables.preparations(db))
        }) else { return }
        let inUse = await engines.buildsInUse()
        for (request, chunk) in archives {
            guard let record = records.first(where: { $0.requests.contains(request) }) else {
                if !preparations.contains(where: { $0.request.id == request }) {
                    try? await write { db in try InstallTables.deleteArchive(request, db) }
                }
                continue
            }
            guard !inUse.contains(request), let host = record.builds.first(where: { $0.request == request })?.host else { continue }
            try? await join(chunk, to: request, of: record.title, from: host)
        }
    }

    private func join(_ chunk: Chunk, to request: BuildRequestID, of title: TitleID, from host: PersonID) async throws(Reason) {
        let key = "archive/" + request.rawValue
        var joined = false
        try await chunks.holding(key, missing: folder.has(chunk.digest) ? [] : [chunk], from: host, layout: 0) { () async throws(Reason) in
            try await chunks.obtain(chunk, from: host, for: request)
            let kept = try await transact { db in try InstallTables.record(title, db) }
            guard var build = kept?.builds.first(where: { $0.request == request }) else { return }
            build.add(chunk)
            try await chunks.place(build)
            joined = try await record(chunk, with: request, of: title)
            try await write { db in try InstallTables.deleteArchive(request, db) }
            board.changed(title)
            reportHeld()
        }
        if !joined { await collect() }
    }

    /// Adds a chunk to the build made for `request`; says whether the game still has it.
    private func record(_ chunk: Chunk, with request: BuildRequestID, of title: TitleID) async throws(Reason) -> Bool {
        try await turn(title) { () async throws(Reason) -> Bool in
            try await self.transact { db in
                guard var record = try InstallTables.record(title, db), record.builds.contains(where: { $0.request == request }) else { return false }
                if record.current?.request == request { record.current?.add(chunk) }
                if record.fallback?.request == request { record.fallback?.add(chunk) }
                try InstallTables.save(record, db)
                return true
            }
        }
    }

    func cacheBytes(of title: TitleID, build: InstalledBuild) async -> Int64 {
        guard let runtime = try? engines.runtime(for: build) else { return 0 }
        return await runtime.cacheBytes(of: title)
    }

    /// Clears what every engine cached for a game; `busy` while a session runs it.
    func clearCache(of title: TitleID) async throws(Reason) {
        for engine in engines.all {
            try await engine.runtime.clearCache(of: title)
        }
        try await write { db in try InstallTables.setCacheClear(title, false, db) }
    }

    /// Clears a deleted game's caches, or, while a session still runs it, at a cleanup after it.
    func dropCache(of title: TitleID) async {
        do throws(Reason) {
            try await clearCache(of: title)
        } catch {
            try? await write { db in try InstallTables.setCacheClear(title, true, db) }
        }
    }

    /// Clears the caches of deleted games whose sessions have ended since.
    func clearPendingCaches() async {
        let titles = (try? await transact { db in try InstallTables.cacheClears(db) }) ?? []
        for title in titles {
            try? await clearCache(of: title)
        }
    }
}
