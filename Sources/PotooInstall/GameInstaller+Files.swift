import Foundation
import GRDB
import PotooInterface
import Synchronization

/// Space promised to one piece of work until it ends, and the chunks it will fetch, in order.
struct Reservation: Sendable {
    var bytes: Int64
    var chunks: [Chunk]

    var digests: Set<Digest> { Set(chunks.map(\.digest)) }
}

extension GameInstaller {
    /// Refuses work that wouldn't fit next to everything already promised, saying how much it
    /// needs and how much there is; otherwise promises it the space. Missing chunks count whole,
    /// since a partial download may have to start over; one another piece of work already fetches
    /// is counted once, by that work; one the host on this Mac holds is linked and takes nothing.
    func admit(_ key: String, missing: [Chunk], from host: PersonID, layout: Int64) async throws(Reason) {
        let free = try await storage.availableBytes(in: .installs)
        let linked = await linkable(missing, from: host)
        let others = reservations.filter { $0.key != key }.values
        let claimed = others.reduce(into: Set<Digest>()) { $0.formUnion($1.digests) }
        let own = missing.filter { !claimed.contains($0.digest) && linked[$0.digest] == nil }.reduce(Int64(0)) { $0 + $1.size } + layout
        let available = free - others.reduce(0) { $0 + $1.bytes }
        guard own + FreeSpace.reserve <= available else {
            throw Reason.notEnoughSpace(needed: own + FreeSpace.reserve, available: available, volume: folder.volumeName)
        }
        reservations[key] = Reservation(bytes: own, chunks: missing)
        wantsChanged()
    }

    /// Ends the promise `admit` made to a piece of work.
    func release(_ key: String) {
        reservations[key] = nil
        wantsChanged()
    }

    /// Makes sure a chunk is in the store. One transfer runs per digest: a second caller waits for
    /// the first instead of writing the same download, and a transfer stops only when nobody
    /// waits for it any more.
    func obtain(_ chunk: Chunk, from host: PersonID, for request: BuildRequestID) async throws(Reason) {
        let digest = chunk.digest
        guard !folder.has(digest) else { return }
        let transfer = transfers[digest] ?? startTransfer(chunk, from: host, for: request)
        let waiter = UUID()
        transferWaiters[digest, default: []].insert(waiter)
        let result = await withTaskCancellationHandler {
            await transfer.result
        } onCancel: {
            Task { await self.abandon(digest, waiter) }
        }
        transferWaiters[digest]?.remove(waiter)
        if case .failure(let error) = result {
            throw Reason(error)
        }
    }

    private func startTransfer(_ chunk: Chunk, from host: PersonID, for request: BuildRequestID) -> Task<Void, any Error> {
        let digest = chunk.digest
        let task = Task<Void, any Error> {
            defer { self.endTransfer(digest) }
            if await !self.handOver(chunk, from: host) {
                let destination = try self.folder.startDownload(digest)
                let latest = LatestProgress()
                try await self.client.fetch(chunk, of: request, to: destination) { progress in
                    latest.set(progress)
                    Task { await self.progressed(digest, progress) }
                }
                if let final = latest.value {
                    self.progressed(digest, final)
                }
                guard try await self.client.verify(chunk, at: destination) else {
                    self.folder.removeDownload(digest)
                    throw Reason.damagedFile
                }
            }
            try self.folder.keep(digest)
            self.filesEpoch += 1
        }
        transfers[digest] = task
        return task
    }

    private func endTransfer(_ digest: Digest) {
        transfers[digest] = nil
        transferWaiters[digest] = nil
        cableFrom[digest] = nil
        wantsChanged()
    }

    private func abandon(_ digest: Digest, _ waiter: UUID) {
        guard var waiters = transferWaiters[digest] else { return }
        waiters.remove(waiter)
        transferWaiters[digest] = waiters
        if waiters.isEmpty {
            transfers[digest]?.cancel()
        }
    }

    func progressed(_ digest: Digest, _ progress: TransferProgress) {
        heldFromStart(digest, progress)
        let moment = now()
        for title in downloads.keys where downloads[title]?.update(digest, progress, at: moment) == true {
            publishProgress(title)
        }
    }

    /// Has the engine runtime lay a build out in a staging folder, then moves it into place over
    /// any older layout of the same build. The runtime links stored chunks into the layout, so
    /// they are made read-only first.
    func place(_ build: InstallRecord.Build) async throws(Reason) {
        let request = build.request
        let staged = InstalledBuild(
            request: request,
            artifact: build.artifact,
            files: Dictionary(uniqueKeysWithValues: build.chunks(for: device).map { ($0.digest, folder.chunk($0.digest)) }),
            folder: folder.placing(request),
            joined: build.joined(for: device)
        )
        let entry = placements.enter(request)
        defer { placements.leave(request, entry) }
        await entry.previous?.value
        placing.insert(request)
        defer { placing.remove(request) }
        try? FileManager.default.removeItem(at: staged.folder)
        try folder.seal(staged.files.values)
        try await engines.runtime(for: staged).place(staged)
        try folder.keepBuild(request)
        filesEpoch += 1
    }

    /// Deletes files nothing refers to: not a build on record, not a preparation (running or
    /// failed, so a retry reuses what it fetched), not a build a session is running (even one
    /// that left its record), not work in flight. Runs only at points where the installer itself
    /// ends nothing a session uses: at startup, and after a first launch, a rollback, a deletion
    /// or a reclaim. If files were added while it read the records, it reads them again.
    func collect() async {
        while true {
            let epoch = filesEpoch
            let inUse = await buildsInUse()
            guard let (records, preparations, retired) = try? await transact({ db in
                (try InstallTables.records(db), try InstallTables.preparations(db), try InstallTables.retired(db))
            }) else { return }
            guard epoch == filesEpoch else { continue }
            var protected = InstallFolder.Protected()
            for build in records.flatMap(\.builds) + retired.filter({ inUse.contains($0.request) }) {
                protected.digests.formUnion(digests(of: build))
                protected.requests.insert(build.request)
            }
            for preparation in preparations {
                protected.digests.formUnion(preparation.artifact.map { $0.uniqueChunks(for: device).map(\.digest) } ?? [])
                protected.requests.insert(preparation.request.id)
            }
            protected.digests.formUnion(transfers.keys)
            protected.digests.formUnion(reservations.values.flatMap(\.digests))
            protected.requests.formUnion(placing)
            folder.collect(keeping: protected)
            let gone = retired.map(\.request).filter { !inUse.contains($0) }
            try? await write { db in
                for request in gone { try InstallTables.deleteRetired(request, db) }
            }
            return
        }
    }

    /// Lays out again the kept builds whose engine reports their files as copies of the stored
    /// chunks, from those chunks, so each chunk is stored once whatever put the copies there (a
    /// build placed before placing linked, a move that wrote what it found in full). Only whole
    /// builds nothing runs: a missing chunk is the restore's to fetch, not this.
    func relink() async {
        guard let records = try? await transact({ db in try InstallTables.records(db) }) else { return }
        let inUse = await buildsInUse()
        for build in records.flatMap(\.builds) where !inUse.contains(build.request) && isWhole(build) {
            let kept = folder.installed(build, on: device)
            guard let runtime = try? engines.runtime(for: kept), await !runtime.sharesStore(kept) else { continue }
            do throws(Reason) {
                try await place(build)
                log.note("request=\(build.request.rawValue) phase=relinked")
            } catch {
                log.problem("request=\(build.request.rawValue) phase=relink-failed reason=\(error.logged)")
            }
        }
    }

    /// The builds sessions are running now, by request, across every registered engine.
    func buildsInUse() async -> Set<BuildRequestID> {
        var inUse: Set<BuildRequestID> = []
        for engine in engines.all {
            for running in await engine.runtime.runningSessions() {
                inUse.insert(running.evidence.buildRequest)
            }
        }
        return inUse
    }

    func startRestore(_ title: TitleID) {
        guard restores[title] == nil else { return }
        if phases[title]?.owner == nil {
            phases[title] = nil
        }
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
        hub.send(title)
    }

    /// Finishes a rollback that waits for its fallback: repairs the fallback, then rolls back in
    /// the game's turn, as long as the record still waits for that same fallback.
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
        hub.send(title)
    }

    /// Runs `attempt` until it succeeds or the task is cancelled, waiting longer after each
    /// failure (one second, doubling, at most ten minutes) and showing the latest reason.
    private func retrying(_ title: TitleID, _ work: String, _ attempt: () async throws(Reason) -> Void) async {
        var delay = Duration.seconds(1)
        while !Task.isCancelled {
            do throws(Reason) {
                try await attempt()
                if phases[title]?.owner == nil {
                    phases[title] = nil
                }
                log.note("title=\(title.rawValue) phase=\(work)-done")
                return
            } catch {
                log.problem("title=\(title.rawValue) phase=\(work)-failed reason=\(error.logged) retry-s=\(delay.components.seconds)")
                if phases[title] == nil || phases[title]?.owner == nil {
                    phases[title] = Phase(owner: nil, preparation: .failed(error))
                    hub.send(title)
                }
            }
            try? await Task.sleep(for: delay)
            delay = min(delay * 2, .seconds(600))
        }
    }

    /// Brings a game's builds back to whole, leaving alone a build a session runs. When
    /// `checkingStore` (verify), stored chunks are checked too, and a running build makes it `busy`.
    func restore(_ title: TitleID, checkingStore: Bool) async throws(Reason) {
        let record = try await transact { db in try InstallTables.record(title, db) }
        guard let record else { throw .notInstalled }
        let inUse = await buildsInUse()
        if checkingStore, record.builds.contains(where: { inUse.contains($0.request) }) {
            throw .busy
        }
        for build in record.builds where !inUse.contains(build.request) {
            try await restoreBuild(build, checkingStore: checkingStore)
        }
        hub.send(title)
    }

    /// Fetches a build's missing (or, when `checkingStore`, failing) chunks again under its own
    /// request, within the space check, and lays it out afresh, since its folder may hold a
    /// damaged copy. A failure drops nothing.
    func restoreBuild(_ build: InstallRecord.Build, checkingStore: Bool) async throws(Reason) {
        let chunks = build.chunks(for: device)
        if checkingStore {
            for chunk in chunks where folder.has(chunk.digest) {
                guard try await !client.verify(chunk, at: folder.chunk(chunk.digest)) else { continue }
                folder.remove(chunk.digest)
            }
        }
        let key = "restore/" + build.request.rawValue
        let missing = chunks.filter { !folder.has($0.digest) }
        try await admit(key, missing: missing, from: build.host, layout: layoutBytes(of: build.artifact))
        defer { release(key) }
        for chunk in missing {
            try await obtain(chunk, from: build.host, for: build.request)
        }
        try await place(build)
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
