import Foundation
import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import GRDB
import PotooBurrow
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
    private static let log = Log("saves")

    /// Snapshots kept per slot: the newest commits, and the newest of the other kinds.
    static let keptCommits = 30
    static let keptOthers = 10

    private let database: any DatabaseWriter
    private let device: DeviceID
    private let cloud: (any SaveCloud)?
    private let runtime: RuntimeLookup
    private let storage: any AppStorage
    private let settings: (any SettingsStore)?
    private let hub = EventHub<SaveChange>()
    private var burrow: AppData?
    private var peer: String?
    private var listener: Task<Void, Never>?

    deinit {
        listener?.cancel()
    }

    public init(database: any DatabaseWriter, device: DeviceID, cloud: (any SaveCloud)?, runtime: @escaping RuntimeLookup, storage: any AppStorage, settings: (any SettingsStore)?) throws(Reason) {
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

    /// The cloud a slot's save syncs with: the player's, for the slot that carries it; nil for
    /// a player who keeps saves on this device only.
    private func cloud(for slot: UserSlot) -> (any SaveCloud)? {
        slot.syncsToCloud ? cloud : nil
    }

    public func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        try await compare(title, slot: slot, expected: expected).check
    }

    public func standing(of title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveStanding {
        let compared = try await compare(title, slot: slot, expected: expected)
        let report: SaveReport?
        if let known = compared.report {
            report = known
        } else {
            report = try? await runtime(title).saveReport(of: title, slot: slot, cloudFolder: storage.folder(.temporary))
        }
        return SaveStanding(cloud: compared.cloud, folder: compared.folder, local: report?.local, cloudCopy: compared.folder == nil ? nil : report?.cloud, check: compared.check)
    }

    private struct Comparison {
        var cloud: SaveCloudStatus?
        var folder: URL?
        var report: SaveReport?
        var check: SaveCheck
    }

    private func compare(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> Comparison {
        guard let cloud = cloud(for: slot) else { return Comparison(check: .ready(SaveDecision(choice: .offline))) }
        let status = await cloud.status()
        switch status {
        case .available: break
        case .signedOut: return Comparison(cloud: status, check: .ask(.cloudUnavailable(.cloudUnavailable)))
        case .unavailable(let reason): return Comparison(cloud: status, check: .ask(.cloudUnavailable(reason)))
        }
        let folder: URL
        do throws(Reason) {
            try await cloud.download(title)
            folder = try await cloud.folder(of: title)
        } catch {
            return Comparison(cloud: status, check: .ask(.cloudUnavailable(error)))
        }
        await appendWaiting()
        let report = try await runtime(title).saveReport(of: title, slot: slot, cloudFolder: folder)
        let alwaysAsk = await settings?.value(of: Self.alwaysAsk, for: nil)?.value == .bool(true)
        let check = SaveRule.check(local: report.local, cloud: report.cloud, lineage: try await lineage(of: title, slot: slot), expected: expected, alwaysAsk: alwaysAsk)
        return Comparison(cloud: status, folder: folder, report: report, check: check)
    }

    public func plan(_ title: TitleID, slot: UserSlot, decision: SaveDecision) async throws(Reason) -> SavePlan {
        let engine = try await runtime(title)
        let syncing = decision.choice == .offline ? nil : cloud(for: slot)
        let folder = try await syncing?.folder(of: title)
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder ?? storage.folder(.temporary))
        if syncing != nil, report.cloud?.digest != decision.against { throw .cloudChanged }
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

    public func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason) {
        let id = SaveLineageEntry.commitID(session: session, slot: commit.slot, number: commit.number)
        let done: Bool
        let peer = peer
        do {
            done = try await database.write { db in
                if let kept = try Bool.fetchOne(db, sql: "SELECT kept FROM \(SavesTables.lineage) WHERE id = ?", arguments: [id]) { return kept }
                let parent = try SavesTables.currentEntry(of: title, slot: commit.slot, in: db)
                try SavesTables.insert(SaveLineageEntry(id: id, title: title, slot: commit.slot, digest: commit.digest, parents: parent.map { [$0] } ?? [], device: device, peer: peer, gameBuild: gameBuild, at: commit.at, origin: .played), in: db)
                return false
            }
        } catch {
            throw Reason(error)
        }
        await appendWaiting()
        guard !done else { return }
        let engine = try await runtime(title)
        do throws(Reason) {
            try await keep(.commit, of: title, slot: commit.slot, number: commit.number, digest: commit.digest, gameBuild: gameBuild, at: commit.at, entry: id) { target throws(Reason) in
                try await engine.snapshotSave(of: title, slot: commit.slot, commit: commit.number, to: target)
            }
        } catch {
            guard error == .notFound else { throw error }
        }
        do {
            try await database.write { db in
                try db.execute(sql: "UPDATE \(SavesTables.lineage) SET kept = 1 WHERE id = ?", arguments: [id])
            }
        } catch {
            throw Reason(error)
        }
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        let root = storage.folder(.snapshots)
        return (try? await database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? ORDER BY commitNumber, id", arguments: [title.rawValue, slot.rawValue]).map { row in
                SaveSnapshot(title: title, slot: slot, commit: row["commitNumber"], gameBuild: GameBuildID(row["gameBuild"] as String), digest: Digest(row["digest"] as String), taken: row["taken"], location: root.appendingPathComponent(row["folder"] as String, isDirectory: true))
            }
        }) ?? []
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let engine = try await runtime(snapshot.title)
        let history = try await lineage(of: snapshot.title, slot: snapshot.slot)
        _ = try await put(snapshot, origin: .restored, gameBuild: snapshot.gameBuild, source: await entry(of: snapshot), engine: engine, history: history)
    }

    public func findSaves(in source: URL, of title: TitleID?) async throws(Reason) -> [FoundSave] {
        let staging = storage.folder(.temporary).appendingPathComponent("found-saves", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        return try await runtime(title ?? Self.anyGame).findSaves(in: source, of: title, staging: staging)
    }

    private static let anyGame = TitleID("0000000000000000")

    public func importSave(_ save: FoundSave, of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion? {
        let engine = try await runtime(title)
        let history = try await lineage(of: title, slot: slot)
        guard history.version(of: save.digest) == nil else { return nil }
        try await keepOutsideSave(save.folder, of: title, slot: slot, digest: save.digest, taken: save.saved)
        guard let kept = await snapshots(of: title, slot: slot).first(where: { $0.digest == save.digest }) else { throw Reason.notFound.with(["save": "outside"]) }
        return try await put(kept, origin: .converted, gameBuild: nil, source: nil, engine: engine, history: history)
    }

    /// Puts a kept snapshot in the slot: the save it displaces is kept first, then the lineage
    /// records the put on top of the slot's current save.
    private func put(_ snapshot: SaveSnapshot, origin: SaveOrigin, gameBuild: GameBuildID?, source: String?, engine: any EngineRuntime, history: SaveLineage) async throws(Reason) -> SaveVersion {
        let report = try await engine.saveReport(of: snapshot.title, slot: snapshot.slot, cloudFolder: storage.folder(.temporary))
        if let displaced = report.local, displaced.digest != snapshot.digest {
            let known = history.version(of: displaced.digest)
            try await keep(.replaced, of: snapshot.title, slot: snapshot.slot, digest: displaced.digest, gameBuild: known?.gameBuild, entry: known?.id) { target throws(Reason) in
                try await engine.exportLocalSave(of: snapshot.title, slot: snapshot.slot, to: target)
            }
        }
        let put = try await engine.restoreSave(of: snapshot.title, slot: snapshot.slot, from: snapshot.location)
        do {
            try await database.write { [device, peer] db in
                let parent = try SavesTables.currentEntry(of: snapshot.title, slot: snapshot.slot, in: db)
                try SavesTables.insert(SaveLineageEntry(title: snapshot.title, slot: snapshot.slot, digest: put.digest, parents: parent.map { [$0] } ?? [], device: device, peer: peer, gameBuild: gameBuild, at: Date(), origin: origin, source: source), in: db)
            }
        } catch {
            throw Reason(error)
        }
        await appendWaiting()
        await send(snapshot.title, slot: snapshot.slot)
        hub.send(.changed(snapshot.title))
        return put
    }

    public func keepOutsideSave(_ folder: URL, of title: TitleID, slot: UserSlot, digest: Digest, taken: Date) async throws(Reason) {
        try await keep(.outside, of: title, slot: slot, digest: digest, gameBuild: nil, at: taken, entry: nil) { target throws(Reason) in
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

    public func policy(of title: TitleID) async -> SavePolicy {
        ((try? await database.read { db in try SavesTables.policy(of: title, in: db) }) ?? nil) ?? .standard(for: title)
    }

    public func setPolicy(_ policy: SavePolicy) async throws(Reason) {
        guard policy.hasValidConsoleUser else { throw .malformed }
        do {
            try await database.write { db in
                try SavesTables.store(policy, in: db)
                try SavesTables.outbox.write(policy, in: db)
            }
        } catch {
            throw Reason(error)
        }
        hub.send(.changed(policy.title))
        await pump()
    }

    /// Starts syncing title policies through Burrow: hands over what waited and takes in the
    /// person's other devices' choices.
    public func connect(_ data: AppData, as device: String) async {
        burrow = data
        peer = device
        listener?.cancel()
        let changes = data.changes(in: LatestRecords<String, SavePolicy>(SavePolicy.self))
        listener = Task { [weak self] in
            for await _ in changes { await self?.absorbPolicies() }
        }
        await pump()
        await absorbPolicies()
    }

    public func sendWaiting() async {
        await appendWaiting()
        let slots = (try? await database.read { db in try SavesTables.slots(in: db) }) ?? []
        for (title, slot) in slots { await send(title, slot: slot) }
    }

    /// Sends the slot's save when it is the tip of the one line of play and the cloud doesn't
    /// hold it: what a restore or a conversion put in place, or a session couldn't send. A fork
    /// waits for the player's choice, and the engine's send replaces only the cloud version it
    /// last saw, so another device's newer save is never overwritten.
    private func send(_ title: TitleID, slot: UserSlot) async {
        guard let cloud = cloud(for: slot), case .available = await cloud.status() else { return }
        do throws(Reason) {
            try await cloud.download(title)
            let history = try await lineage(of: title, slot: slot)
            guard !history.forked, let tip = history.heads.first else { return }
            let folder = try await cloud.folder(of: title)
            let engine = try await runtime(title)
            let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder)
            guard let local = report.local, local.digest == tip.digest, report.cloud?.digest != local.digest else { return }
            _ = try await engine.sendSave(of: title, slot: slot, cloudFolder: folder)
        } catch {
            Self.log.problem("send title=\(title.rawValue) reason=\(error.code)")
        }
    }

    private func pump() async {
        guard let burrow else { return }
        try? await SavesTables.outbox.pump(database, to: burrow)
    }

    private func absorbPolicies() async {
        guard let burrow,
              let fence = try? await database.read({ db in try SavesTables.outbox.fence(in: db) }),
              let policies = try? await burrow.values(in: LatestRecords<String, SavePolicy>(SavePolicy.self))
        else { return }
        let changed = (try? await database.write { db -> [TitleID] in
            var changed: [TitleID] = []
            for (key, policy) in policies where key == policy.recordKey && policy.hasValidConsoleUser {
                guard try SavesTables.outbox.mayAdopt(SavePolicy.self, key: key, since: fence, in: db), try SavesTables.policy(of: policy.title, in: db) != policy else { continue }
                try SavesTables.store(policy, in: db)
                changed.append(policy.title)
            }
            return changed
        }) ?? []
        for title in changed { hub.send(.changed(title)) }
    }

    public nonisolated func changes() -> AsyncStream<SaveChange> {
        hub.subscribe()
    }

    /// The slot's history from every device: what the cloud folder holds, and this device's own
    /// entries not yet written there.
    public func lineage(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveLineage {
        let own = (try? await database.read { db in try SavesTables.entries(of: title, slot: slot, in: db) }) ?? []
        let shared = (try? await cloud(for: slot)?.lineage(of: title, slot: slot))?.entries ?? []
        let ids = Set(shared.map(\.id))
        return SaveLineage(shared + own.filter { !ids.contains($0.id) })
    }

    /// Where the session starts in the lineage: a choice entry when the decision settles heads or
    /// takes content whose history hasn't arrived here, else the version itself, or nothing when
    /// it starts without a save.
    private func record(_ decision: SaveDecision, chosen: Digest?, of title: TitleID, slot: UserSlot, history: SaveLineage) async throws(Reason) {
        let start = chosen.flatMap { history.version(of: $0) }
        var written: SaveLineageEntry?
        if let chosen, !decision.settles.isEmpty || start == nil {
            let picked = history.entries.first { decision.settles.contains($0.id) && $0.digest == chosen } ?? start
            written = SaveLineageEntry(title: title, slot: slot, digest: chosen, parents: decision.settles, device: device, peer: peer, gameBuild: picked?.gameBuild, at: Date(), origin: .chosen, source: picked?.id)
        }
        let entry = written
        let current = written ?? start
        do {
            try await database.write { db in
                if let entry { try SavesTables.insert(entry, in: db) }
                if let current { try SavesTables.setCurrent(current, in: db) } else { try SavesTables.clearCurrent(of: title, slot: slot, in: db) }
            }
        } catch {
            throw Reason(error)
        }
        await appendWaiting()
    }

    private func entry(of snapshot: SaveSnapshot) async -> String? {
        let root = storage.folder(.snapshots)
        let rows = (try? await database.read { db in
            try Row.fetchAll(db, sql: "SELECT folder, entry FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ?", arguments: [snapshot.title.rawValue, snapshot.slot.rawValue])
                .map { (folder: $0["folder"] as String, entry: $0["entry"] as String?) }
        }) ?? []
        let location = snapshot.location.standardizedFileURL.path
        return rows.first { root.appendingPathComponent($0.folder, isDirectory: true).standardizedFileURL.path == location }?.entry
    }

    private func appendWaiting() async {
        guard let cloud, case .available = await cloud.status() else { return }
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
        var sql = "SELECT 1 FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND digest = ?"
        var arguments: StatementArguments = [title.rawValue, slot.rawValue, digest.rawValue]
        if kind == .commit {
            sql += " AND kind = ? AND commitNumber = ?"
            arguments += [kind.rawValue, number]
        }
        let query = sql
        let values = arguments
        let exists = (try? await database.read { db in try Bool.fetchOne(db, sql: query, arguments: values) ?? false }) ?? false
        if exists { return }
        let relative = "\(title.rawValue)/\(slot.rawValue)/\(kind.rawValue)-\(UUID().uuidString)"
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
