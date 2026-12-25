import Foundation
import GRDB
import PotooInterface

extension SavesModule {
    static let keptCommits = 30
    static let keptOthers = 10
    private static let anyGame = TitleID("0000000000000000")

    static func backupFolder(of title: TitleID, part: SavePart, kind: String) -> String {
        "\(title.rawValue)/\(part.rawValue)/\(kind)-\(UUID().uuidString)"
    }

    public func snapshots(of title: TitleID, part: SavePart) async throws(Reason) -> [SaveSnapshot] {
        await Self.log.attempt("ready title=\(title.rawValue)") { try await ready(title) }
        let root = storage.folder(.snapshots)
        return try await reading(store) { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? ORDER BY commitNumber, id", arguments: [title.rawValue, part.rawValue]).map { row in
                SaveSnapshot(title: title, part: part, commit: row["commitNumber"], gameBuild: GameBuildID(row["gameBuild"] as String), digest: Digest(row["digest"] as String), taken: row["taken"], location: root.appendingPathComponent(row["folder"] as String, isDirectory: true))
            }
        }
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let game = try await ready(snapshot.title)
        _ = try await put(snapshot, origin: .restored, gameBuild: snapshot.gameBuild, source: try await entry(of: snapshot), runtime: game.runtime, history: try await knownLineage(of: snapshot.title, part: snapshot.part))
    }

    public func deleteSnapshot(_ snapshot: SaveSnapshot) async throws(Reason) {
        let root = storage.folder(.snapshots)
        let location = snapshot.location.standardizedFileURL.path
        let folder = try await writing(store) { db -> String? in
            let rows = try Row.fetchAll(db, sql: "SELECT id, folder FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ?", arguments: [snapshot.title.rawValue, snapshot.part.rawValue])
            guard let row = rows.first(where: { root.appendingPathComponent($0["folder"] as String, isDirectory: true).standardizedFileURL.path == location }) else { return nil }
            try db.execute(sql: "DELETE FROM \(SavesTables.snapshot) WHERE id = ?", arguments: [row["id"] as Int64])
            return row["folder"]
        }
        guard let folder else { throw Reason.notFound.with(["save": "snapshot"]) }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(folder, isDirectory: true))
        hub.send(.changed(snapshot.title))
    }

    public func findSaves(in source: URL, of title: TitleID?) async throws(Reason) -> [FoundSave] {
        let staging = storage.folder(.temporary).appendingPathComponent("found-saves", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        return try await engine(title ?? Self.anyGame).runtime.findSaves(in: source, of: title, staging: staging)
    }

    public func importSave(_ save: FoundSave, of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion? {
        let game = try await ready(title)
        let kinds = try await kinds(of: title, game)
        let certain = game.build != nil || kinds == [.device]
        let part = SavePart(certain && kinds.count == 1 ? kinds.first! : save.kind, of: slot)
        let history = try await knownLineage(of: title, part: part)
        guard history.version(of: save.digest) == nil else { return nil }
        try await copyOutsideSave(save.folder, of: title, part: part, digest: save.digest, taken: save.saved)
        guard let kept = try await snapshots(of: title, part: part).first(where: { $0.digest == save.digest }) else { throw Reason.notFound.with(["save": "outside"]) }
        let version = try await put(kept, origin: .converted, gameBuild: nil, source: nil, runtime: game.runtime, history: history)
        if let console = save.consoleUser, slot == self.slot {
            var policy = await policy(of: title)
            policy.consoleUser = console
            policy.chosen = Date()
            try await setPolicy(policy)
        }
        return version
    }

    /// Only its build tells that a game keeps nothing but the device's save, so one brought in
    /// before the game was installed waited as its player's.
    func takeEarlyImport(of title: TitleID, _ game: GameEngine, from place: SaveCloudPlace?) async throws(Reason) {
        guard let build = game.build, await game.runtime.saveKinds(of: build) == [.device] else { return }
        try await once("\(title.rawValue)/early") { module async throws(Reason) in
            let early = SavePart.player(module.slot)
            guard try await module.lineage(of: title, part: .device).entries.isEmpty else { return }
            let history = try await module.lineage(of: title, part: early)
            guard !history.forked, let tip = history.heads.first else { return }
            let held = try await game.runtime.saveReport(of: title, part: .device, cloud: place)
            guard [held.local, held.cloud].compactMap({ $0 }).allSatisfy({ $0.digest == tip.digest }) else { return }
            let report = try await game.runtime.saveReport(of: title, part: early, cloud: place)
            let folder = module.storage.folder(.temporary).appendingPathComponent("early-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            if report.local?.digest == tip.digest {
                try await game.runtime.exportLocalSave(of: title, part: early, to: folder)
            } else if let place, report.cloud?.digest == tip.digest {
                try await game.runtime.exportCloudSave(of: title, part: early, cloud: place, expecting: tip.digest, to: folder)
            } else {
                return
            }
            try await module.copyOutsideSave(folder, of: title, part: .device, digest: tip.digest, taken: tip.at)
            guard let kept = try await module.snapshots(of: title, part: .device).first(where: { $0.digest == tip.digest }) else { throw Reason.notFound.with(["save": "early"]) }
            _ = try await module.put(kept, origin: .converted, gameBuild: nil, source: nil, runtime: game.runtime, history: SaveLineage([]))
        }
    }

    private func put(_ snapshot: SaveSnapshot, origin: SaveOrigin, gameBuild: GameBuildID?, source: String?, runtime: any EngineRuntime, history: SaveLineage) async throws(Reason) -> SaveVersion {
        let title = snapshot.title, part = snapshot.part
        let report = try await runtime.saveReport(of: title, part: part, cloud: nil)
        if let displaced = report.local, displaced.digest != snapshot.digest {
            let known = history.version(of: displaced.digest)
            try await keep(.replaced, of: title, part: part, digest: displaced.digest, gameBuild: known?.gameBuild, entry: known?.id) { target throws(Reason) in
                try await runtime.exportLocalSave(of: title, part: part, to: target)
            }
        }
        let put = try await runtime.restoreSave(of: title, part: part, from: snapshot.location)
        try await writing(store) { [device, peer] db in
            let parent = try SavesTables.currentEntry(of: title, part: part, in: db)
            try SavesTables.insert(SaveLineageEntry(title: title, part: part, digest: put.digest, parents: parent.map { [$0] } ?? [], device: device, peer: peer, gameBuild: gameBuild, at: Date(), origin: origin, source: source), in: db)
        }
        await appendWaiting()
        await trim(title, part)
        await send(title, part)
        hub.send(.changed(title))
        return put
    }

    public func keepOutsideSave(_ folder: URL, of title: TitleID, part: SavePart, digest: Digest, taken: Date) async throws(Reason) {
        try await copyOutsideSave(folder, of: title, part: part, digest: digest, taken: taken)
        await trim(title, part)
    }

    private func copyOutsideSave(_ folder: URL, of title: TitleID, part: SavePart, digest: Digest, taken: Date) async throws(Reason) {
        try await keep(.outside, of: title, part: part, digest: digest, gameBuild: nil, at: taken, entry: nil) { target throws(Reason) in
            do {
                for item in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    try FileManager.default.copyItem(at: item, to: target.appendingPathComponent(item.lastPathComponent))
                }
            } catch {
                throw Reason(error)
            }
        }
        hub.send(.changed(title))
    }

    public func eraseSaves(of slot: UserSlot) async throws(Reason) {
        let before = try await reading(database) { db in try SavesTables.parts(in: db) }
        let known = try await reading(store) { db in try SavesTables.parts(in: db) }
        for title in Set((before + known).map(\.0)).sorted() {
            let game = try await ready(title)
            guard try await isOwn(title, slot, game) else { continue }
            try await game.runtime.eraseSave(of: title, part: .player(slot))
        }
        let folders = try await writing(store) { db in try SavesTables.erase(slot, in: db) }
        for folder in folders { try? FileManager.default.removeItem(at: storage.folder(.snapshots).appendingPathComponent(folder, isDirectory: true)) }
    }

    /// The first slot's place held a device's save too before those had their own, and only the
    /// game's build tells which.
    private func isOwn(_ title: TitleID, _ slot: UserSlot, _ game: GameEngine) async throws(Reason) -> Bool {
        if slot != .primary { return true }
        if let build = game.build { return await game.runtime.saveKinds(of: build).contains(.player) }
        return try await reading(store) { db in try SavesTables.parts(in: db).contains { $0 == (title, .player(slot)) } }
    }

    private func entry(of snapshot: SaveSnapshot) async throws(Reason) -> String? {
        let root = storage.folder(.snapshots)
        let rows = try await reading(store) { db in
            try Row.fetchAll(db, sql: "SELECT folder, entry FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ?", arguments: [snapshot.title.rawValue, snapshot.part.rawValue])
                .map { (folder: $0["folder"] as String, entry: $0["entry"] as String?) }
        }
        let location = snapshot.location.standardizedFileURL.path
        return rows.first { root.appendingPathComponent($0.folder, isDirectory: true).standardizedFileURL.path == location }?.entry
    }

    func keep(_ kind: SnapshotKind, of title: TitleID, part: SavePart, number: Int = 0, digest: Digest, gameBuild: GameBuildID?, at: Date = Date(), entry: String?, copy: (URL) async throws(Reason) -> Void) async throws(Reason) {
        var sql = "SELECT 1 FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND digest = ?"
        var arguments: StatementArguments = [title.rawValue, part.rawValue, digest.rawValue]
        if kind == .commit {
            sql += " AND kind = ? AND commitNumber = ?"
            arguments += [kind.rawValue, number]
        }
        let query = sql
        let values = arguments
        let exists = try await reading(store) { db in try Bool.fetchOne(db, sql: query, arguments: values) ?? false }
        if exists { return }
        let relative = Self.backupFolder(of: title, part: part, kind: kind.rawValue)
        let target = storage.folder(.snapshots).appendingPathComponent(relative, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        do throws(Reason) {
            try await copy(target)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        try await writing(store) { db in
            try db.execute(
                sql: "INSERT OR IGNORE INTO \(SavesTables.snapshot) (title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                arguments: [title.rawValue, part.rawValue, kind.rawValue, number, gameBuild?.rawValue ?? "", digest.rawValue, at, entry, relative]
            )
        }
    }

    /// Runs once what kept the snapshots is done: until then the oldest may be the very one being
    /// put back.
    func trim(_ title: TitleID, _ part: SavePart) async {
        let removed: [String]
        do throws(Reason) {
            removed = try await writing(store) { db in
                try Self.expired(of: title, part: part, "kind = 'commit'", keeping: Self.keptCommits, in: db) + Self.expired(of: title, part: part, "kind != 'commit'", keeping: Self.keptOthers, in: db)
            }
        } catch {
            return Self.log.problem("trim title=\(title.rawValue) reason=\(error.code)")
        }
        for folder in removed {
            try? FileManager.default.removeItem(at: storage.folder(.snapshots).appendingPathComponent(folder, isDirectory: true))
        }
    }

    private static func expired(of title: TitleID, part: SavePart, _ kinds: String, keeping: Int, in db: Database) throws -> [String] {
        let old = try Row.fetchAll(db, sql: "SELECT id, folder FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND \(kinds) ORDER BY id DESC LIMIT -1 OFFSET ?", arguments: [title.rawValue, part.rawValue, keeping])
        for row in old { try db.execute(sql: "DELETE FROM \(SavesTables.snapshot) WHERE id = ?", arguments: [row["id"] as Int64]) }
        return old.map { $0["folder"] }
    }
}
