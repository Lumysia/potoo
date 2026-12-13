import Foundation
import GRDB
import PotooInterface

/// Saves on this device: the pre-launch comparison, the plan the engine follows, the save
/// lineage that travels with the save, snapshots and restores. The engine's own sync is the only
/// cloud writer; this module decides whether it runs and which version a session starts from.
public actor SavesModule: Saves {
    public typealias RuntimeLookup = @Sendable (TitleID) async throws(Reason) -> any EngineRuntime

    /// The module's own settings, registered at startup.
    public static let settings: [SettingDefinition] = [
        SettingDefinition(
            id: alwaysAsk,
            kind: .toggle,
            title: "Always ask which save to use",
            summary: "Ask before every launch where this device's save and the cloud's differ, even when one clearly follows the other.",
            group: "Saves",
            defaultValue: Varying(.bool(false)),
            scope: .global,
            effect: .immediately,
            delivery: .module
        ),
    ]
    static let alwaysAsk: SettingID = "app.saves.always-ask"

    /// Snapshots kept per slot: the newest commits, and the newest of the other kinds.
    static let keptCommits = 30
    static let keptOthers = 10

    private let database: any DatabaseWriter
    private let device: DeviceID
    private let cloud: any SaveCloud
    private let runtime: RuntimeLookup
    private let storage: any AppStorage
    private let settings: (any SettingsStore)?
    private let hub = EventHub<SaveChange>()

    public init(database: any DatabaseWriter, device: DeviceID, cloud: any SaveCloud, runtime: @escaping RuntimeLookup, storage: any AppStorage, settings: (any SettingsStore)?) throws(Reason) {
        self.database = database
        self.device = device
        self.cloud = cloud
        self.runtime = runtime
        self.storage = storage
        self.settings = settings
        do {
            try SavesTables.migrator().migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    public func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        guard slot.syncsToCloud else { return .ready(SaveDecision(choice: .offline)) }
        switch await cloud.status() {
        case .available: break
        case .signedOut: return .ask(.cloudUnavailable(.cloudUnavailable))
        case .unavailable(let reason): return .ask(.cloudUnavailable(reason))
        }
        let folder: URL
        do throws(Reason) {
            try await cloud.download(title)
            folder = try await cloud.folder(of: title)
        } catch {
            return .ask(.cloudUnavailable(error))
        }
        await appendWaiting()
        let report = try await runtime(title).saveReport(of: title, slot: slot, cloudFolder: folder)
        let alwaysAsk = await settings?.value(of: Self.alwaysAsk, for: nil)?.value == .bool(true)
        return SaveRule.check(local: report.local, cloud: report.cloud, lineage: try await lineage(of: title, slot: slot), expected: expected, device: device, alwaysAsk: alwaysAsk)
    }

    public func plan(_ title: TitleID, slot: UserSlot, decision: SaveDecision) async throws(Reason) -> SavePlan {
        let engine = try await runtime(title)
        let syncing = slot.syncsToCloud && decision.choice != .offline
        let folder = syncing ? try await cloud.folder(of: title) : nil
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder ?? storage.folder(.temporary))
        if syncing, report.cloud?.digest != decision.against { throw .cloudChanged }
        let history = try await lineage(of: title, slot: slot)
        if let folder, decision.choice == .local, let replaced = report.cloud, replaced.digest != report.local?.digest {
            try await keep(.replaced, of: title, slot: slot, digest: replaced.digest, gameBuild: history.version(of: replaced.digest)?.gameBuild, entry: history.version(of: replaced.digest)?.id) { target throws(Reason) in
                try await engine.exportCloudSave(of: title, slot: slot, cloudFolder: folder, to: target)
            }
        }
        if decision.choice == .cloud, let replaced = report.local, replaced.digest != report.cloud?.digest {
            try await keep(.replaced, of: title, slot: slot, digest: replaced.digest, gameBuild: history.version(of: replaced.digest)?.gameBuild, entry: history.version(of: replaced.digest)?.id) { target throws(Reason) in
                try await engine.exportLocalSave(of: title, slot: slot, to: target)
            }
        }
        let chosen = decision.choice == .cloud ? report.cloud?.digest : report.local?.digest
        try await record(decision, chosen: chosen, of: title, slot: slot, history: history)
        guard let folder else { return .localOnly }
        return SavePlan(choice: decision.choice, against: decision.against, cloudFolder: folder)
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, gameBuild: GameBuildID, clean: Bool) async {
        let known = (try? await database.read { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND kind = ? AND commitNumber = ? AND digest = ?", arguments: [title.rawValue, commit.slot.rawValue, SnapshotKind.commit.rawValue, commit.number, commit.digest.rawValue]) ?? false
        }) ?? false
        guard !known else { return }
        let parent = try? await database.read { db in try SavesTables.currentEntry(of: title, slot: commit.slot, in: db) }
        let entry = SaveLineageEntry(title: title, slot: commit.slot, digest: commit.digest, parents: parent.flatMap { $0 }.map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: commit.at, origin: .played, clean: clean)
        do {
            try await database.write { db in try SavesTables.insert(entry, in: db) }
        } catch {
            return
        }
        await appendWaiting()
        do throws(Reason) {
            let engine = try await runtime(title)
            try await keep(.commit, of: title, slot: commit.slot, number: commit.number, digest: commit.digest, gameBuild: gameBuild, at: commit.at, entry: entry.id) { target throws(Reason) in
                try await engine.snapshotSave(of: title, slot: commit.slot, commit: commit.number, to: target)
            }
        } catch {
            return
        }
        hub.send(.committed(title, commit))
    }

    /// Snapshots by commit; whether each is clean is read from the lineage now, so a history that
    /// arrives late makes it clean once the chain is complete.
    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        let root = storage.folder(.snapshots)
        let history = (try? await lineage(of: title, slot: slot)) ?? SaveLineage([])
        let byID = Dictionary(history.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (try? await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? ORDER BY commitNumber, id", arguments: [title.rawValue, slot.rawValue]).map { row in
                let entry = (row["entry"] as String?).flatMap { byID[$0] }
                return SaveSnapshot(title: title, slot: slot, commit: row["commitNumber"], gameBuild: GameBuildID(row["gameBuild"] as String), digest: Digest(row["digest"] as String), taken: row["taken"], clean: entry.map(history.isClean) ?? false, location: root.appendingPathComponent(row["folder"] as String, isDirectory: true))
            }
        }) ?? []
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let engine = try await runtime(snapshot.title)
        let restored = try await engine.restoreSave(of: snapshot.title, slot: snapshot.slot, from: snapshot.location)
        let parent = try? await database.read { db in try SavesTables.currentEntry(of: snapshot.title, slot: snapshot.slot, in: db) }
        let entry = SaveLineageEntry(title: snapshot.title, slot: snapshot.slot, digest: restored.digest, parents: parent.flatMap { $0 }.map { [$0] } ?? [], device: device, gameBuild: snapshot.gameBuild, at: Date(), origin: .restored, clean: snapshot.clean)
        do {
            try await database.write { db in try SavesTables.insert(entry, in: db) }
        } catch {
            throw Reason(error)
        }
        await appendWaiting()
        hub.send(.changed(snapshot.title))
    }

    public func policy(of title: TitleID) async -> UserIDPolicy {
        let stored = try? await database.read { db in
            try String.fetchOne(db, sql: "SELECT policy FROM \(SavesTables.policy) WHERE title = ?", arguments: [title.rawValue])
        }
        return stored.flatMap { $0 }.flatMap(UserIDPolicy.init(rawValue:)) ?? .perDevice
    }

    public func setPolicy(_ policy: UserIDPolicy, of title: TitleID) async throws(Reason) {
        do {
            try await database.write { db in
                try db.execute(sql: "INSERT OR REPLACE INTO \(SavesTables.policy) (title, policy) VALUES (?, ?)", arguments: [title.rawValue, policy.rawValue])
            }
        } catch {
            throw Reason(error)
        }
        hub.send(.changed(title))
    }

    public nonisolated func changes() -> AsyncStream<SaveChange> {
        hub.subscribe()
    }

    /// The slot's history from every device: what the cloud folder holds, and this device's own
    /// entries not yet written there.
    func lineage(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveLineage {
        let own = (try? await database.read { db in try SavesTables.entries(of: title, slot: slot, in: db) }) ?? []
        let shared = slot.syncsToCloud ? ((try? await cloud.lineage(of: title, slot: slot))?.entries ?? []) : []
        let ids = Set(shared.map(\.id))
        return SaveLineage(shared + own.filter { !ids.contains($0.id) })
    }

    /// Where the session starts in the lineage: a choice entry when the decision settles heads, a
    /// restored entry when this device falls back to an older version on its own line (provisional
    /// saves put back), else the version itself.
    private func record(_ decision: SaveDecision, chosen: Digest?, of title: TitleID, slot: UserSlot, history: SaveLineage) async throws(Reason) {
        guard let chosen else { return }
        let start = history.version(of: chosen)
        var written: SaveLineageEntry?
        if !decision.settles.isEmpty {
            let picked = history.entries.first { decision.settles.contains($0.id) && $0.digest == chosen } ?? start
            written = SaveLineageEntry(title: title, slot: slot, digest: chosen, parents: decision.settles, device: device, gameBuild: picked?.gameBuild, at: Date(), origin: .chosen, clean: true, chosen: picked?.id)
        } else if let start, history.heads.count == 1, let head = history.heads.first, head.id != start.id, head.device == device, history.isOnPath(start.digest, to: head) {
            written = SaveLineageEntry(title: title, slot: slot, digest: start.digest, parents: [head.id], device: device, gameBuild: start.gameBuild, at: Date(), origin: .restored, clean: start.clean)
        }
        let entry = written
        let current = written ?? start
        do {
            try await database.write { db in
                if let entry { try SavesTables.insert(entry, in: db) }
                if let current { try SavesTables.setCurrent(current, in: db) }
            }
        } catch {
            throw Reason(error)
        }
        await appendWaiting()
    }

    private func appendWaiting() async {
        guard case .available = await cloud.status() else { return }
        let waiting = (try? await database.read { db in try SavesTables.unappended(in: db) }) ?? []
        for entry in waiting where entry.slot.syncsToCloud {
            do throws(Reason) {
                try await cloud.append(entry)
            } catch {
                return
            }
            _ = try? await database.write { db in
                try db.execute(sql: "UPDATE \(SavesTables.lineage) SET appended = 1 WHERE id = ?", arguments: [entry.id])
            }
        }
    }

    private func keep(_ kind: SnapshotKind, of title: TitleID, slot: UserSlot, number: Int = 0, digest: Digest, gameBuild: GameBuildID?, at: Date = Date(), entry: String?, copy: (URL) async throws(Reason) -> Void) async throws(Reason) {
        let exists = (try? await database.read { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND digest = ?", arguments: [title.rawValue, slot.rawValue, digest.rawValue]) ?? false
        }) ?? false
        if exists, kind != .commit { return }
        let relative = "\(title.rawValue)/\(slot.rawValue)/\(kind.rawValue)-\(UUID().uuidString)"
        let target = storage.folder(.snapshots).appendingPathComponent(relative, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        try await copy(target)
        let removed: [String]
        do {
            removed = try await database.write { db in
                try db.execute(
                    sql: "INSERT OR IGNORE INTO \(SavesTables.snapshot) (title, slot, kind, commitNumber, gameBuild, digest, taken, entry, folder) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    arguments: [title.rawValue, slot.rawValue, kind.rawValue, number, gameBuild?.rawValue ?? "", digest.rawValue, at, entry, relative]
                )
                return try Self.expired(of: title, slot: slot, kind: kind, in: db)
            }
        } catch {
            throw Reason(error)
        }
        for folder in removed {
            try? FileManager.default.removeItem(at: storage.folder(.snapshots).appendingPathComponent(folder, isDirectory: true))
        }
    }

    private static func expired(of title: TitleID, slot: UserSlot, kind: SnapshotKind, in db: Database) throws -> [String] {
        let keep = kind == .commit ? keptCommits : keptOthers
        let kindFilter = kind == .commit ? "kind = 'commit'" : "kind != 'commit'"
        let old = try Row.fetchAll(db, sql: "SELECT id, folder FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND \(kindFilter) ORDER BY taken DESC, id DESC LIMIT -1 OFFSET ?", arguments: [title.rawValue, slot.rawValue, keep])
        for row in old { try db.execute(sql: "DELETE FROM \(SavesTables.snapshot) WHERE id = ?", arguments: [row["id"] as Int64]) }
        return old.map { $0["folder"] }
    }
}
