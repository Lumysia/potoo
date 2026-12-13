import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import Foundation
import GRDB
import PotooInterface

extension GameInstaller {
    /// Syncs install intents through Burrow from now on: hands over what waited, and follows
    /// intents other devices write for this one (install remotely, or withdraw).
    public func connect(_ data: AppData) {
        burrow = data
        let intents = data.changes(in: LatestRecords<String, InstallIntent>(InstallIntent.self))
        listeners.append(Task { [weak self] in
            for await values in intents { await self?.absorb(intents: values) }
        })
        pumpRecords()
    }

    public func reclaimable() async -> [Reclaimable] {
        let records = (try? await database.read { db in try InstallTables.records(db) }) ?? []
        var items: [Reclaimable] = []
        for record in records {
            let others = Set(records.filter { $0.title != record.title }.flatMap { $0.builds.flatMap { digests(of: $0) } })
            if let fallback = record.fallback {
                let current = record.current.map { Set(digests(of: $0)) } ?? []
                let bytes = folder.size(of: Set(digests(of: fallback)).subtracting(others).subtracting(current)) + layoutBytes(of: fallback.artifact)
                items.append(Reclaimable(title: record.title, kind: .fallback, bytes: bytes))
            }
            if !record.isEmpty {
                let bytes = folder.size(of: Set(record.builds.flatMap { digests(of: $0) }).subtracting(others))
                    + record.builds.reduce(0) { $0 + layoutBytes(of: $1.artifact) }
                items.append(Reclaimable(title: record.title, kind: .installed, bytes: bytes))
            }
        }
        return items.sorted { ($0.bytes, $1.title) > ($1.bytes, $0.title) }
    }

    public func reclaim(_ item: Reclaimable) async throws(Reason) {
        try await write { db in
            guard var record = try InstallTables.record(item.title, db) else { throw Reason.notInstalled }
            let hosts = record.builds.map(\.host)
            switch item.kind {
            case .fallback:
                guard record.fallback != nil else { throw Reason.noFallback }
                record.fallback = nil
            case .installed:
                record.current = nil
                record.fallback = nil
                record.awaitingFirstLaunch = false
            }
            try InstallTables.save(record, db)
            try InstallTables.markHeldChanged(hosts, db)
        }
        await collect()
        hub.send(item.title)
        pumpHeld()
    }

    /// Refuses a download that wouldn't fit, saying how much it needs and how much there is.
    func checkSpace(for missing: [Chunk], layout: Int64) async throws(Reason) {
        let download = missing.reduce(Int64(0)) { $0 + max(0, $1.size - folder.downloadedBytes($1.digest)) }
        let needed = download + layout + Self.reserve
        let available = try await storage.availableBytes()
        guard needed <= available else {
            throw Reason.notEnoughSpace.with(["needed": String(needed), "available": String(available)])
        }
    }

    /// Repairs builds whose files went missing while the app was closed (a restore to a new
    /// device brings the records without the files, which are kept out of backups): the missing
    /// chunks are fetched again under the build's own request and the build is laid out again.
    /// Nothing else is dropped meanwhile, so the chunks still there are reused.
    func reconcile() async {
        let records = (try? await database.read { db in try InstallTables.records(db) }) ?? []
        for record in records {
            let broken = record.builds.filter { !isWhole($0) }
            guard !broken.isEmpty else { continue }
            repairs[record.title] = Task { await self.repair(record.title, broken) }
        }
    }

    func isWhole(_ build: InstallRecord.Build) -> Bool {
        folder.hasBuild(build.request) && build.artifact.chunks(for: device).allSatisfy { folder.has($0.digest) }
    }

    private func repair(_ title: TitleID, _ builds: [InstallRecord.Build]) async {
        for build in builds {
            let missing = Array(Set(build.artifact.chunks(for: device).filter { !folder.has($0.digest) }))
            downloads[title] = DownloadProgress(reusedLocally: 0, chunks: Dictionary(uniqueKeysWithValues: missing.map { ($0.digest, TransferProgress(toDownload: $0.size)) }))
            do throws(Reason) {
                for chunk in missing.sorted(by: { $0.digest < $1.digest }) {
                    try await fetch(chunk, of: build.request, for: title)
                }
                if !folder.hasBuild(build.request) {
                    try await place(build.artifact, request: build.request)
                }
            } catch {
                await drop(build, of: title)
            }
        }
        repairs[title] = nil
        clearPhase(title)
    }

    /// Gives up on a build that can't be repaired; the fallback takes over when there is one,
    /// and a game left with nothing is prepared again if this device still wants it.
    private func drop(_ build: InstallRecord.Build, of title: TitleID) async {
        let empty = (try? await database.write { db -> Bool in
            guard var record = try InstallTables.record(title, db) else { return false }
            if record.fallback == build {
                record.fallback = nil
            } else if record.current == build {
                record.current = record.fallback
                record.fallback = nil
                record.awaitingFirstLaunch = false
            }
            try InstallTables.save(record, db)
            try InstallTables.markHeldChanged([build.host], db)
            if record.isEmpty { try InstallTables.setCursor(nil, for: title, db) }
            return record.isEmpty
        }) ?? false
        hub.send(title)
        pumpHeld()
        if empty, await wants(title) {
            await begin(title)
        }
    }

    /// Deletes files nothing refers to. Runs only when no session can be using a dropped build:
    /// at startup, and after a first launch, a rollback, a deletion or a reclaim.
    func collect() async {
        guard let stored = try? await database.read({ db in (try InstallTables.records(db), try InstallTables.preparations(db)) }) else { return }
        let (records, preparations) = stored
        let running = preparations.filter { $0.failure == nil }
        let installed = Set(records.flatMap { $0.builds.flatMap { digests(of: $0) } })
        folder.collect(
            keeping: installed,
            downloads: installed.union(running.flatMap { $0.artifact.map { artifact in artifact.chunks(for: device).map(\.digest) } ?? [] }),
            builds: Set(records.flatMap { $0.builds.map(\.request) }),
            placing: Set(running.map(\.request.id))
        )
    }

    /// Tells each host whose builds changed here which of its chunks this device still keeps.
    func pumpHeld() {
        Task { await self.reportHeld() }
    }

    private func reportHeld() async {
        guard let stored = try? await database.read({ db in (try InstallTables.heldChanged(db), try InstallTables.records(db)) }) else { return }
        let (hosts, records) = stored
        for host in hosts {
            let chunks = Set(records.flatMap { $0.builds.filter { $0.host == host }.flatMap { digests(of: $0) } })
            do {
                try await client.reportHeld(HeldChunks(device: device.id, chunks: chunks.sorted()), to: host)
                try await database.write { db in try InstallTables.clearHeldChanged(host, db) }
            } catch {
                continue
            }
        }
    }

    func pumpRecords() {
        guard let burrow else { return }
        guard !pumping else {
            pumpAgain = true
            return
        }
        pumping = true
        Task {
            repeat {
                pumpAgain = false
                try? await InstallTables.outbox.pump(database, to: burrow)
            } while pumpAgain
            pumping = false
        }
    }

    private func absorb(intents: [String: InstallIntent]) async {
        let arrived = (try? await database.write { db -> [InstallIntent] in
            let pending = try InstallTables.outbox.pendingKeys(of: InstallIntent.self, in: db)
            let local = Dictionary(uniqueKeysWithValues: try InstallTables.intents(db).map { ($0.recordKey, $0) })
            var arrived: [InstallIntent] = []
            for (key, intent) in intents where !pending.contains(key) && key == intent.recordKey && local[key] != intent {
                try InstallTables.storeIntent(intent, db)
                arrived.append(intent)
            }
            return arrived
        }) ?? []
        for intent in arrived where intent.device == device.id {
            if intent.wanted {
                if await wantedButMissing().contains(intent.title) { await begin(intent.title) }
            } else {
                await withdraw(intent.title)
            }
        }
    }

    /// Another device withdrew this device's intent: remove the game here without writing a new intent.
    private func withdraw(_ title: TitleID) async {
        await cancel(title)
        try? await database.write { db in try Self.forget(title, db) }
        await collect()
        hub.send(title)
        pumpHeld()
    }

    /// What a build's laid-out folder takes beyond its chunks: the runtime clones the data chunks
    /// (no extra space on APFS, and a clone's size can't be told from a copy's) and unpacks the
    /// code chunk, so the folder is counted as the code chunk once more.
    func layoutBytes(of artifact: ArtifactManifest) -> Int64 {
        artifact.chunks(for: device).filter { $0.role == .code }.reduce(0) { $0 + $1.size }
    }

    func digests(of build: InstallRecord.Build) -> [Digest] {
        build.artifact.chunks(for: device).map(\.digest)
    }
}
