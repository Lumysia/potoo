import Foundation
import GRDB
import PotooInterface

extension GameInstaller {
    public func reclaimable() async -> [Reclaimable] {
        let (records, preparations) = (try? await transact { db in (try InstallTables.records(db), try InstallTables.preparations(db)) }) ?? ([], [])
        let preparing = Set(preparations.flatMap { $0.artifact?.uniqueChunks(for: device).map(\.digest) ?? [] })
        let shared = await chunks.sharedWithThisMac(records.flatMap(\.builds))
        var items: [Reclaimable] = []
        for record in records {
            let others = Set(records.filter { $0.title != record.title }.flatMap { $0.builds.flatMap { digests(of: $0) } }).union(preparing)
            if let fallback = record.fallback {
                let current = record.current.map { Set(digests(of: $0)) } ?? []
                let kept = Set(digests(of: fallback)).subtracting(others).subtracting(current)
                items.append(offer(.fallback, of: record.title, digests: kept, layouts: [fallback], shared: shared, builds: [fallback.request]))
            }
            if !record.isEmpty {
                let kept = Set(record.builds.flatMap { digests(of: $0) }).subtracting(others)
                items.append(offer(.installed, of: record.title, digests: kept, layouts: record.builds, shared: shared, builds: record.requests))
            }
        }
        for record in records {
            guard let current = record.current else { continue }
            let bytes = await cacheBytes(of: record.title, build: folder.installed(current, on: device))
            if bytes > 0 {
                items.append(Reclaimable(title: record.title, kind: .cache, bytes: bytes, builds: []))
            }
        }
        return items.sorted { ($0.bytes, $1.title) > ($1.bytes, $0.title) }
    }

    /// An offer for chunks and the layouts of builds. `bytes` is what giving them up frees, so a
    /// chunk the host on this Mac holds as the same file is left out of it and counted in
    /// `shared`, which keeps every offer's size on disk the same whoever else holds the files.
    private func offer(_ kind: Reclaimable.Kind, of title: TitleID, digests: Set<Digest>, layouts: [InstallRecord.Build], shared: Set<Digest>, builds: Set<BuildRequestID>) -> Reclaimable {
        Reclaimable(
            title: title,
            kind: kind,
            bytes: folder.size(of: digests.subtracting(shared)) + layouts.reduce(0) { $0 + layoutBytes(of: $1.artifact) },
            shared: folder.size(of: digests.intersection(shared)),
            builds: builds
        )
    }

    /// Frees what an offer named, only if the game still has exactly those builds. Removing the
    /// installed build with no update on its way is a deletion: the game is no longer wanted
    /// here, so the next start doesn't download it again.
    public func reclaim(_ item: Reclaimable) async throws(Reason) {
        if item.kind == .cache {
            try await clearCache(of: item.title)
            board.changed(item.title)
            return
        }
        let withdrawn = InstallIntent(device: device.id, title: item.title, wanted: false, at: now())
        let effects = try await turn(item.title) { () async throws(Reason) -> Effects in
            let deleted = try await self.transact { db -> Bool in
                var record = try InstallTables.recordOrEmpty(item.title, db)
                switch item.kind {
                case .fallback:
                    guard let fallback = record.fallback, item.builds == [fallback.request] else { throw Reason.notFound }
                    record.fallback = nil
                    try InstallTables.save(record, db)
                    return false
                case .installed:
                    guard !record.isEmpty, item.builds == record.requests else { throw Reason.notFound }
                    guard try InstallTables.preparation(item.title, db) == nil else {
                        try InstallTables.save(InstallRecord(title: item.title), db)
                        return false
                    }
                    try InstallTables.writeIntent(withdrawn, db)
                    _ = try Self.forget(item.title, db)
                    return true
                case .cache:
                    return false
                }
            }
            if deleted { self.stopWork(on: item.title) }
            return Effects(collect: true)
        }
        await apply(effects, to: item.title)
    }
}
