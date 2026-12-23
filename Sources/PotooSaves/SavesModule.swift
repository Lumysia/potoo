import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// Saves on this device, for the player who plays: the pre-launch comparison, the plan the engine
/// follows, the save lineage that travels with the save, snapshots and restores. The engine's own
/// sync is the only cloud writer; this module decides whether it runs and which version a session
/// starts from. The history and backups of every save here are the device's, whoever plays, since
/// the device's own save is shared and a game can save for several players in one session.
public actor SavesModule: Saves {
    /// The engine that runs a game here, and the installed build when there is one.
    public struct GameEngine: Sendable {
        public var runtime: any EngineRuntime
        public var build: InstalledBuild?

        public init(runtime: any EngineRuntime, build: InstalledBuild?) {
            self.runtime = runtime
            self.build = build
        }
    }

    public typealias EngineLookup = @Sendable (TitleID) async throws(Reason) -> GameEngine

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
    static let log = Log("saves")

    let database: any DatabaseWriter
    let store: any DatabaseWriter
    let player: PlayerID
    let slot: UserSlot
    let device: DeviceID
    let cloud: (any SaveCloud)?
    let people: @Sendable () async throws(Reason) -> [UserSlot: PersonID]
    let engine: EngineLookup
    let storage: any AppStorage
    let settings: (any SettingsStore)?
    let hub = EventHub<SaveChange>()
    let records: RecordSync
    var peer: String?
    var listener: Task<Void, Never>?
    var separating: [String: Task<Result<Void, Reason>, Never>] = [:]

    deinit {
        listener?.cancel()
    }

    /// `database` holds what is the player's alone and `store` what the device keeps of every
    /// save; `people` names who plays in each slot, the online players only.
    public init(database: any DatabaseWriter, store: any DatabaseWriter, player: Player, device: DeviceID, cloud: (any SaveCloud)?, people: @escaping @Sendable () async throws(Reason) -> [UserSlot: PersonID], engine: @escaping EngineLookup, storage: any AppStorage, settings: (any SettingsStore)?) throws(Reason) {
        self.database = database
        self.store = store
        self.player = player.id
        slot = player.slot
        self.device = device
        self.cloud = cloud
        self.people = people
        self.engine = engine
        self.storage = storage
        self.settings = settings
        records = RecordSync(SavesTables.outbox, in: database)
        do {
            try SavesTables.playerMigrator().migrate(database)
            try SavesTables.deviceMigrator().migrate(store)
        } catch {
            throw Reason(error)
        }
    }

    /// The game's engine, with the saves it had from before each kind had its own place carried over.
    func ready(_ title: TitleID) async throws(Reason) -> GameEngine {
        let game = try await engine(title)
        try await separate(title, game)
        return game
    }

    /// What the game keeps: what its build says, or without one what this device has of it.
    func kinds(of title: TitleID, _ game: GameEngine) async throws(Reason) -> Set<SaveKind> {
        if let build = game.build { return await game.runtime.saveKinds(of: build) }
        let known = try await reading(store) { db in try SavesTables.parts(in: db).filter { $0.0 == title }.map(\.1.kind) }
        return known.isEmpty ? [.player] : Set(known)
    }

    public func parts(of title: TitleID, for slot: UserSlot) async -> [SavePart] {
        let kinds = await Self.log.attempt("read-kinds title=\(title.rawValue)") { try await self.kinds(of: title, try await ready(title)) } ?? [.player]
        return SaveKind.allCases.filter(kinds.contains).map { SavePart($0, of: slot) }
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason) {
        let game = try await ready(title)
        let part = try await kinds(of: title, game) == [.device] ? .device : commit.part
        let id = SaveLineageEntry.commitID(session: session, part: commit.part, number: commit.number)
        let peer = peer, device = device
        let done = try await writing(store) { db in
            if let kept = try Bool.fetchOne(db, sql: "SELECT kept FROM \(SavesTables.lineage) WHERE id = ?", arguments: [id]) { return kept }
            let parent = try SavesTables.currentEntry(of: title, part: part, in: db)
            try SavesTables.insert(SaveLineageEntry(id: id, title: title, part: part, digest: commit.digest, parents: parent.map { [$0] } ?? [], device: device, peer: peer, gameBuild: gameBuild, at: commit.at, origin: .played), in: db)
            return false
        }
        await appendWaiting()
        guard !done else { return }
        do throws(Reason) {
            try await keep(.commit, of: title, part: part, number: commit.number, digest: commit.digest, gameBuild: gameBuild, at: commit.at, entry: id) { target throws(Reason) in
                try await game.runtime.snapshotSave(of: title, part: commit.part, commit: commit.number, to: target)
            }
        } catch {
            guard error == .notFound else { throw error }
        }
        try await writing(store) { db in
            try db.execute(sql: "UPDATE \(SavesTables.lineage) SET kept = 1 WHERE id = ?", arguments: [id])
        }
        await trim(title, part)
        hub.send(.committed(title, commit))
    }

    public func sendWaiting() async {
        await appendWaiting()
        let parts = await Self.log.attempt("read-parts") { try await reading(store) { db in try SavesTables.parts(in: db) } } ?? []
        for (title, part) in parts { await send(title, part) }
    }

    /// Sends a save when it is the tip of the one line of play and the cloud doesn't hold it:
    /// what a restore or a conversion put in place, or a session couldn't send. A fork waits for
    /// the player's choice, and the engine's send replaces only the cloud version it last saw, so
    /// another device's newer save is never overwritten.
    func send(_ title: TitleID, _ part: SavePart) async {
        guard let cloud, case .available = await cloud.status() else { return }
        do throws(Reason) {
            guard try await owner(of: part) != nil else { return }
            let game = try await ready(title)
            try await cloud.download(title)
            let place = try await place(of: title, in: cloud)
            try await separateCloud(title, game, cloud, into: place)
            let history = try await lineage(of: title, part: part)
            guard !history.forked, let tip = history.heads.first else { return }
            let report = try await game.runtime.saveReport(of: title, part: part, cloud: place)
            guard let local = report.local, local.digest == tip.digest, report.cloud?.digest != local.digest else { return }
            _ = try await game.runtime.sendSave(of: title, part: part, cloud: place)
        } catch {
            Self.log.problem("send title=\(title.rawValue) reason=\(error.code)")
        }
    }

    public nonisolated func changes() -> AsyncStream<SaveChange> {
        hub.subscribe()
    }

    /// The save's history from every device: what the cloud folder holds, and this device's own
    /// entries not yet written there. Throws when the cloud is there and its part can't be read,
    /// since a history without the other devices would hide a fork.
    public func lineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage {
        var shared: [SaveLineageEntry] = []
        if let cloud, case .available = await cloud.status(), let owner = try await owner(of: part) {
            shared = try await cloud.lineage(of: title, owner: owner, as: part).entries
        }
        return try await lineage(of: title, part: part, sharing: shared)
    }

    /// The history as far as this device can tell now, for a step that goes on without the cloud.
    func knownLineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage {
        do throws(Reason) {
            return try await lineage(of: title, part: part)
        } catch {
            Self.log.problem("cloud lineage title=\(title.rawValue) reason=\(error.code)")
            return try await lineage(of: title, part: part, sharing: [])
        }
    }

    private func lineage(of title: TitleID, part: SavePart, sharing shared: [SaveLineageEntry]) async throws(Reason) -> SaveLineage {
        let own = try await reading(store) { db in try SavesTables.entries(of: title, part: part, in: db) }
        var seen: Set<String> = []
        return SaveLineage((shared + own).filter { seen.insert($0.id).inserted })
    }

    /// Whose the save is in the cloud; nil for a player who keeps saves on this device only.
    func owner(of part: SavePart) async throws(Reason) -> SaveOwner? {
        switch part {
        case .device: .device
        case .player(let slot): try await people()[slot].map(SaveOwner.person)
        }
    }

    func place(of title: TitleID, in cloud: any SaveCloud) async throws(Reason) -> SaveCloudPlace {
        SaveCloudPlace(folder: try await cloud.folder(of: title), people: try await people())
    }

    func appendWaiting() async {
        guard let cloud, case .available = await cloud.status() else { return }
        let waiting = await Self.log.attempt("read-unappended") { try await reading(store) { db in try SavesTables.unappended(in: db) } } ?? []
        var stuck: Set<TitleID> = []
        for entry in waiting where !stuck.contains(entry.title) {
            do throws(Reason) {
                guard let owner = try await owner(of: entry.part) else { continue }
                try await cloud.append(entry, owner: owner)
            } catch {
                Self.log.problem("lineage title=\(entry.title.rawValue) reason=\(error.code)")
                stuck.insert(entry.title)
                continue
            }
            await Self.log.attempt("mark-appended") {
                try await writing(store) { db in
                    try db.execute(sql: "UPDATE \(SavesTables.lineage) SET appended = 1 WHERE id = ?", arguments: [entry.id])
                }
            }
        }
    }

    func reading<T: Sendable>(_ database: any DatabaseWriter, _ body: @Sendable (Database) throws -> T) async throws(Reason) -> T {
        do {
            return try await database.read(body)
        } catch {
            throw Reason(error)
        }
    }

    @discardableResult
    func writing<T: Sendable>(_ database: any DatabaseWriter, _ body: @Sendable (Database) throws -> T) async throws(Reason) -> T {
        do {
            return try await database.write(body)
        } catch {
            throw Reason(error)
        }
    }
}
