import Foundation
import GRDB
import PotooInterface
import Synchronization

/// Space promised to one piece of work until it ends, and the chunks it will fetch.
struct Reservation: Sendable {
    var bytes: Int64
    var digests: Set<Digest>
}

extension GameInstaller {
    /// Refuses work that wouldn't fit next to everything already promised, saying how much it
    /// needs and how much there is; otherwise promises it the space. Missing chunks count whole,
    /// since a partial download may have to start over; one another piece of work already fetches
    /// is counted once, by that work.
    func admit(_ key: String, missing: [Chunk], layout: Int64) async throws(Reason) {
        let free = try await storage.availableBytes()
        let others = reservations.filter { $0.key != key }.values
        let claimed = others.reduce(into: Set<Digest>()) { $0.formUnion($1.digests) }
        let own = missing.filter { !claimed.contains($0.digest) }.reduce(Int64(0)) { $0 + $1.size } + layout
        let available = free - others.reduce(0) { $0 + $1.bytes }
        guard own + Self.reserve <= available else {
            throw Reason.notEnoughSpace.with(["needed": String(own + Self.reserve), "available": String(available)])
        }
        reservations[key] = Reservation(bytes: own, digests: Set(missing.map(\.digest)))
    }

    /// Makes sure a chunk is in the store. One transfer runs per digest: a second caller waits for
    /// the first instead of writing the same download, and a transfer stops only when nobody
    /// waits for it any more.
    func obtain(_ chunk: Chunk, for request: BuildRequestID) async throws(Reason) {
        let digest = chunk.digest
        guard !folder.has(digest) else { return }
        let transfer = transfers[digest] ?? startTransfer(chunk, for: request)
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

    private func startTransfer(_ chunk: Chunk, for request: BuildRequestID) -> Task<Void, any Error> {
        let digest = chunk.digest
        let task = Task<Void, any Error> {
            defer { self.endTransfer(digest) }
            let destination = self.folder.download(digest)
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
            try self.folder.keep(digest)
            self.filesEpoch += 1
        }
        transfers[digest] = task
        return task
    }

    private func endTransfer(_ digest: Digest) {
        transfers[digest] = nil
        transferWaiters[digest] = nil
    }

    private func abandon(_ digest: Digest, _ waiter: UUID) {
        guard var waiters = transferWaiters[digest] else { return }
        waiters.remove(waiter)
        transferWaiters[digest] = waiters
        if waiters.isEmpty {
            transfers[digest]?.cancel()
        }
    }

    private func progressed(_ digest: Digest, _ progress: TransferProgress) {
        for title in downloads.keys where downloads[title]?.update(digest, progress) == true {
            publishProgress(title)
        }
    }

    /// Has the engine runtime lay a build out in a staging folder, then moves it into place over
    /// any older layout of the same build.
    func place(_ artifact: ArtifactManifest, request: BuildRequestID) async throws(Reason) {
        let staged = InstalledBuild(
            request: request,
            artifact: artifact,
            files: Dictionary(uniqueKeysWithValues: artifact.uniqueChunks(for: device).map { ($0.digest, folder.chunk($0.digest)) }),
            folder: folder.placing(request)
        )
        placing.insert(request)
        defer { placing.remove(request) }
        try? FileManager.default.removeItem(at: staged.folder)
        try await engines.runtime(for: staged).place(staged)
        try folder.keepBuild(request)
        filesEpoch += 1
    }

    /// Deletes files nothing refers to: not a build on record, not a preparation (running or
    /// failed, so a retry reuses what it fetched), not work in flight. Runs only when no session
    /// can be using a dropped build: at startup, and after a first launch, a rollback, a deletion
    /// or a reclaim. If files were added while the records were read, it reads them again.
    func collect() async {
        while true {
            let epoch = filesEpoch
            guard let (records, preparations) = try? await transact({ db in (try InstallTables.records(db), try InstallTables.preparations(db)) }) else { return }
            guard epoch == filesEpoch else { continue }
            var protected = InstallFolder.Protected()
            for build in records.flatMap(\.builds) {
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
            return
        }
    }

    func startRestore(_ title: TitleID) {
        guard restores[title] == nil else { return }
        if phases[title]?.owner == nil {
            phases[title] = nil
        }
        restores[title] = Task { [weak self] in
            guard let self else { return }
            do throws(Reason) {
                try await self.restore(title, checkingStore: false)
            } catch {
                await self.restoreFailed(title, error)
            }
            await self.restoreEnded(title)
        }
    }

    private func restoreFailed(_ title: TitleID, _ reason: Reason) {
        guard phases[title] == nil else { return }
        phases[title] = Phase(owner: nil, preparation: .failed(reason))
        hub.send(title)
    }

    private func restoreEnded(_ title: TitleID) {
        restores[title] = nil
        hub.send(title)
    }

    /// Brings a game's builds back to whole: chunks that are missing (or, when `checkingStore`,
    /// fail their check) are fetched again under the build's own request, within the space
    /// check, and each build is laid out afresh, since its folder may hold a damaged copy. A
    /// failure keeps every build and request; the repair runs again at the next start or verify.
    func restore(_ title: TitleID, checkingStore: Bool) async throws(Reason) {
        let record = try await transact { db in try InstallTables.record(title, db) }
        guard let record else { throw .notInstalled }
        for build in record.builds {
            let chunks = build.artifact.uniqueChunks(for: device)
            if checkingStore {
                for chunk in chunks where folder.has(chunk.digest) {
                    guard try await !client.verify(chunk, at: folder.chunk(chunk.digest)) else { continue }
                    folder.remove(chunk.digest)
                }
            }
            let key = "restore/" + build.request.rawValue
            let missing = chunks.filter { !folder.has($0.digest) }
            try await admit(key, missing: missing, layout: layoutBytes(of: build.artifact))
            defer { reservations[key] = nil }
            for chunk in missing {
                try await obtain(chunk, for: build.request)
            }
            try await place(build.artifact, request: build.request)
        }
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
