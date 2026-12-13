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
        guard slot.syncsToCloud else { return .ready(.offline, against: nil) }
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
        return SaveDecision.check(local: report.local, cloud: report.cloud, lineage: try await lineage(of: title, slot: slot), expected: expected, device: device, alwaysAsk: alwaysAsk)
    }

    public func plan(_ title: TitleID, slot: UserSlot, choice: SaveChoice, against cloudDigest: Digest?, firstLaunch: Bool) async throws(Reason) -> SavePlan {
        let engine = try await runtime(title)
        let folder = slot.syncsToCloud && choice != .offline ? try? await cloud.folder(of: title) : nil
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder ?? storage.folder(.temporary))
        if let local = report.local {
            try await keep(.before, of: title, slot: slot, digest: local.digest, gameBuild: nil) { target throws(Reason) in
                try await engine.snapshotSave(of: title, slot: slot, to: target)
            }
        }
        guard let folder else { return .localOnly }
        if choice == .local, let replaced = report.cloud, replaced.digest != report.local?.digest {
            try await keep(.replaced, of: title, slot: slot, digest: replaced.digest, gameBuild: nil) { target throws(Reason) in
                try await engine.exportCloudSave(of: title, slot: slot, cloudFolder: folder, to: target)
            }
        }
        try await recordChoice(choice, of: title, slot: slot, local: report.local, cloud: report.cloud)
        return SavePlan(choice: choice, against: cloudDigest, cloudFolder: folder, uploadsAllowed: !firstLaunch)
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
        let history = (try? await lineage(of: title, slot: commit.slot)) ?? SaveLineage([entry])
        do throws(Reason) {
            let engine = try await runtime(title)
            try await keep(.commit, of: title, slot: commit.slot, number: commit.number, digest: commit.digest, gameBuild: gameBuild, at: commit.at, clean: history.isClean(entry)) { target throws(Reason) in
                try await engine.snapshotSave(of: title, slot: commit.slot, to: target)
            }
        } catch {
            return
        }
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        let root = storage.folder(.snapshots)
        return (try? await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? ORDER BY commitNumber, id", arguments: [title.rawValue, slot.rawValue]).map { row in
                SaveSnapshot(title: title, slot: slot, commit: row["commitNumber"], gameBuild: GameBuildID(row["gameBuild"] as String), digest: Digest(row["digest"] as String), taken: row["taken"], clean: row["clean"], location: root.appendingPathComponent(row["folder"] as String, isDirectory: true))
            }
        }) ?? []
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let engine = try await runtime(snapshot.title)
        if let local = try await engine.saveReport(of: snapshot.title, slot: snapshot.slot, cloudFolder: storage.folder(.temporary)).local {
            try await keep(.before, of: snapshot.title, slot: snapshot.slot, digest: local.digest, gameBuild: nil) { target throws(Reason) in
                try await engine.snapshotSave(of: snapshot.title, slot: snapshot.slot, to: target)
            }
        }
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

    private func recordChoice(_ choice: SaveChoice, of title: TitleID, slot: UserSlot, local: SaveVersion?, cloud: SaveVersion?) async throws(Reason) {
        let history = try await lineage(of: title, slot: slot)
        guard let chosenDigest = (choice == .cloud ? cloud : local)?.digest else { return }
        let chosen = history.version(of: chosenDigest) ?? SaveLineageEntry(title: title, slot: slot, digest: chosenDigest, parents: [], device: device, gameBuild: nil, at: Date(), origin: .played, clean: false)
        let candidates = history.heads + [local, cloud].compactMap { $0.flatMap { history.version(of: $0.digest) } }
        let others = Set(candidates.filter { $0.id != chosen.id && !history.isOnPath($0.digest, to: chosen) }.map(\.id))
        var written: [SaveLineageEntry] = history.knows(chosenDigest) ? [] : [chosen]
        if !others.isEmpty {
            written.append(SaveLineageEntry(title: title, slot: slot, digest: chosenDigest, parents: [chosen.id] + others.sorted(), device: device, gameBuild: chosen.gameBuild, at: Date(), origin: .chosen, clean: true))
        }
        let current = written.last ?? chosen
        let entries = written
        do {
            try await database.write { db in
                for entry in entries { try SavesTables.insert(entry, in: db) }
                try SavesTables.setCurrent(current, in: db)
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

    private func keep(_ kind: SnapshotKind, of title: TitleID, slot: UserSlot, number: Int = 0, digest: Digest, gameBuild: GameBuildID?, at: Date = Date(), clean: Bool = false, copy: (URL) async throws(Reason) -> Void) async throws(Reason) {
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
                    sql: "INSERT OR IGNORE INTO \(SavesTables.snapshot) (title, slot, kind, commitNumber, gameBuild, digest, taken, clean, folder) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    arguments: [title.rawValue, slot.rawValue, kind.rawValue, number, gameBuild?.rawValue ?? "", digest.rawValue, at, clean, relative]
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
