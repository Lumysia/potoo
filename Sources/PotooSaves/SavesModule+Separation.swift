import Foundation
import GRDB
import PotooInterface

extension SavesModule {
    /// Brings over what a game has here from before players had saves of their own, once for
    /// each player: the saves get their own places, and the history and backups the player's part
    /// kept go to the device's store. Everything is copied; an older version of the app finds all
    /// it had. A game that isn't installed waits, since only its build says what it keeps.
    func separate(_ title: TitleID, _ engine: GameEngine) async throws(Reason) {
        try await once(title, .here) { module async throws(Reason) in
            guard let build = engine.build, try await module.isWaiting(title, .here) else { return }
            let held = try await engine.runtime.separateSaves(of: build)
            let separation = SaveSeparation(kinds: await engine.runtime.saveKinds(of: build), held: held.map { [$0] } ?? [])
            let old = try await module.oldStore(of: title)
            let backups = await module.separateBackups(old.backups, of: title, build: build, runtime: engine.runtime, separation: separation)
            try await module.adopt(old, held: held, separation: separation, backups: backups, of: title)
        }
    }

    /// The same for what the cloud holds, once it is found there with the history that explains it.
    func separateCloud(_ title: TitleID, _ engine: GameEngine, _ cloud: any SaveCloud, into place: SaveCloudPlace) async throws(Reason) {
        try await once(title, .cloud) { module async throws(Reason) in
            guard let build = engine.build, try await module.isWaiting(title, .cloud), let joint = try await cloud.jointSaves(of: title) else { return }
            let here = try await engine.runtime.separateSaves(of: build)
            let there = try await engine.runtime.separateCloudSave(of: build, from: joint.folder, slot: module.slot, into: place)
            let separation = SaveSeparation(kinds: await engine.runtime.saveKinds(of: build), held: [here, there].compactMap { $0 })
            let settled = there.map { there in joint.history.contains { $0.digest == there.digest } } ?? false
            let played = try await module.oldStore(of: title).entries.map(\.entry).filter { $0.part == .player(module.slot) }
            try await module.adopt(joint.history, played: played, separation: separation, settled: settled, of: title)
        }
    }

    private struct OldBackup: Sendable {
        var slot: UserSlot
        var kind: String
        var number: Int
        var gameBuild: String
        var taken: Date
        var entry: String?
        var folder: String
    }

    private struct NewBackup: Sendable {
        var old: OldBackup
        var part: SavePart
        var digest: Digest
        var entry: String?
        var folder: String
    }

    private struct OldStore: Sendable {
        var entries: [(entry: SaveLineageEntry, kept: Bool)]
        var current: [UserSlot: String]
        var backups: [OldBackup]
    }

    /// Runs `work` for a game's place one at a time, so two callers never carry the same things over.
    private func once(_ title: TitleID, _ place: JointPlace, _ work: @escaping @Sendable (isolated SavesModule) async throws(Reason) -> Void) async throws(Reason) {
        let key = "\(title.rawValue)/\(place.rawValue)"
        let task = separating[key] ?? Task {
            do throws(Reason) {
                try await work(self)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        separating[key] = task
        let result = await task.value
        separating[key] = nil
        try result.get()
    }

    private func isWaiting(_ title: TitleID, _ place: JointPlace) async throws(Reason) -> Bool {
        let player = player
        return try await reading(store) { db in try !SavesTables.isSeparated(title, player, place, in: db) }
    }

    private func oldStore(of title: TitleID) async throws(Reason) -> OldStore {
        try await reading(database) { db in
            let entries = try Row.fetchAll(db, sql: "SELECT entry, kept FROM \(SavesTables.lineage) WHERE title = ?", arguments: [title.rawValue])
                .map { (entry: try Wire.decode(SaveLineageEntry.self, from: $0["entry"] as Data), kept: $0["kept"] as Bool) }
            let current = try Row.fetchAll(db, sql: "SELECT slot, entry FROM \(SavesTables.current) WHERE title = ?", arguments: [title.rawValue])
                .compactMap { row in UserSlot(rawValue: row["slot"]).map { ($0, row["entry"] as String) } }
            let backups = try Row.fetchAll(db, sql: "SELECT * FROM \(SavesTables.snapshot) WHERE title = ? ORDER BY id", arguments: [title.rawValue]).compactMap { row in
                UserSlot(rawValue: row["slot"]).map { OldBackup(slot: $0, kind: row["kind"], number: row["commitNumber"], gameBuild: row["gameBuild"], taken: row["taken"], entry: row["entry"], folder: row["folder"]) }
            }
            return OldStore(entries: entries, current: Dictionary(uniqueKeysWithValues: current), backups: backups)
        }
    }

    private func separateBackups(_ backups: [OldBackup], of title: TitleID, build: InstalledBuild, runtime: any EngineRuntime, separation: SaveSeparation) async -> [NewBackup] {
        let root = storage.folder(.snapshots)
        var separated: [NewBackup] = []
        for backup in backups {
            let staging = storage.folder(.temporary).appendingPathComponent("separated-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            guard let joint = try? await runtime.separateCopy(root.appendingPathComponent(backup.folder, isDirectory: true), of: build, into: staging) else {
                Self.log.problem("backup not carried over title=\(title.rawValue) kind=\(backup.kind) number=\(backup.number)")
                continue
            }
            for (kind, version) in joint.parts {
                let part = SavePart(kind, of: backup.slot)
                let folder = Self.backupFolder(of: title, part: part, kind: backup.kind)
                let target = root.appendingPathComponent(folder, isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: staging.appendingPathComponent(kind.rawValue, isDirectory: true), to: target)
                } catch {
                    Self.log.problem("backup not carried over title=\(title.rawValue) kind=\(backup.kind) number=\(backup.number)")
                    continue
                }
                separated.append(NewBackup(old: backup, part: part, digest: version.digest, entry: backup.entry.map { separation.id($0, kind) }, folder: folder))
            }
        }
        return separated
    }

    private func adopt(_ old: OldStore, held: JointSave?, separation: SaveSeparation, backups: [NewBackup], of title: TitleID) async throws(Reason) {
        let slots = Set(old.entries.compactMap { $0.entry.part.slot })
        let kept = Set(old.entries.filter(\.kept).map(\.entry.id))
        let player = player
        do {
            try await writing(store) { db in
                for slot in slots.sorted() {
                    let entries = old.entries.map(\.entry).filter { $0.part == .player(slot) }
                    let separation = slot == .primary ? separation : SaveSeparation(kinds: separation.kinds == [.device] ? [.device] : [.player], held: [])
                    for entry in separation.entries(entries, of: slot) {
                        try SavesTables.record(entry, kept: kept.contains(entry.id), in: db)
                    }
                    for kind in separation.carried {
                        let split = slot == .primary ? held.flatMap { separation.splitID($0, kind) } : nil
                        let part = SavePart(kind, of: slot)
                        let candidates = [split, old.current[slot].map { separation.id($0, kind) }].compactMap { $0 }
                        guard try SavesTables.currentEntry(of: title, part: part, in: db) == nil, let current = try candidates.first(where: { try SavesTables.holds($0, in: db) }) else { continue }
                        try SavesTables.setCurrent(current, of: title, part: part, in: db)
                    }
                }
                for backup in backups {
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO \(SavesTables.snapshot) (title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                        arguments: [title.rawValue, backup.part.rawValue, backup.old.kind, backup.old.number, backup.old.gameBuild, backup.digest.rawValue, backup.old.taken, backup.entry, backup.folder]
                    )
                }
                try SavesTables.setSeparated(title, player, .here, in: db)
            }
        } catch {
            for backup in backups { try? FileManager.default.removeItem(at: storage.folder(.snapshots).appendingPathComponent(backup.folder, isDirectory: true)) }
            throw error
        }
    }

    /// Takes the cloud's history over. `played` is this device's own from before, which can hold
    /// play the cloud never heard of and tells which of the two copies came from the other.
    private func adopt(_ history: [SaveLineageEntry], played: [SaveLineageEntry], separation: SaveSeparation, settled: Bool, of title: TitleID) async throws(Reason) {
        let player = player, slot = slot
        let known = Set(history.map(\.id))
        let history = history + played.filter { !known.contains($0.id) }
        try await writing(store) { db in
            for entry in separation.entries(history, of: slot) { try SavesTables.record(entry, kept: true, in: db) }
            if settled { try SavesTables.setSeparated(title, player, .cloud, in: db) }
        }
    }
}

private extension SavePart {
    var slot: UserSlot? {
        if case .player(let slot) = self { slot } else { nil }
    }
}
