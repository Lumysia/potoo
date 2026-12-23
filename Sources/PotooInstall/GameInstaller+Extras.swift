import Foundation
import GRDB
import PotooInterface

extension GameInstaller {
    /// The stream replays after a restart, so an archive the build already joined is not kept
    /// again.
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

    /// A build is laid out again only while no session runs it, otherwise at the next cleanup
    /// point.
    func joinArchives() async {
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
            guard !Task.isCancelled, joins[request] == nil, !inUse.contains(request), let host = record.builds.first(where: { $0.request == request })?.host else { continue }
            joins[request] = Task { [weak self] in
                try? await self?.join(chunk, to: request, of: record.title, from: host)
                await self?.joinEnded(request)
            }
        }
    }

    private func joinEnded(_ request: BuildRequestID) {
        joins[request] = nil
        ended.yield()
    }

    private func join(_ chunk: Chunk, to request: BuildRequestID, of title: TitleID, from host: PersonRef) async throws(Reason) {
        var joined = false
        try await chunks.holding(Errand(.archive, title: title, request: request), missing: folder.has(chunk.digest) ? [] : [chunk], from: host, layout: 0) { () async throws(Reason) in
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

    func clearCache(of title: TitleID) async throws(Reason) {
        for engine in engines.all {
            try await engine.runtime.clearCache(of: title)
        }
        try await write { db in try InstallTables.setCacheClear(title, false, db) }
    }

    func dropCache(of title: TitleID) async {
        do throws(Reason) {
            try await clearCache(of: title)
        } catch {
            try? await write { db in try InstallTables.setCacheClear(title, true, db) }
        }
    }

    func clearPendingCaches() async {
        let titles = (try? await transact { db in try InstallTables.cacheClears(db) }) ?? []
        for title in titles {
            try? await clearCache(of: title)
        }
    }
}
