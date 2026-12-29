import Foundation
import GRDB
import PotooBurrow
import PotooInterface

public actor SavesModule: Saves {
    public struct GameEngine: Sendable {
        public var runtime: any EngineRuntime
        public var build: InstalledBuild?

        public init(runtime: any EngineRuntime, build: InstalledBuild?) {
            self.runtime = runtime
            self.build = build
        }
    }

    public typealias EngineLookup = @Sendable (TitleID) async throws(Reason) -> GameEngine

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
    let person: PersonRef?
    let slot: UserSlot
    let rows: SaveRows
    let device: DeviceRef
    let cloud: (any SaveCloud)?
    let people: @Sendable () async throws(Reason) -> [UserSlot: PersonRef]
    let engine: EngineLookup
    let storage: any AppStorage
    let settings: (any SettingsStore)?
    let hub = EventHub<SaveChange>()
    let records: RecordSync
    private var beyondMending: Set<TitleID> = []
    var peer: String?
    var isOwnPeer: (@Sendable (String) async -> Bool)?
    var listener: Task<Void, Never>?
    var separating: [String: Task<Result<Void, Reason>, Never>] = [:]

    deinit {
        listener?.cancel()
    }

    public init(database: any DatabaseWriter, store: any DatabaseWriter, player: Player, device: DeviceRef, cloud: (any SaveCloud)?, people: @escaping @Sendable () async throws(Reason) -> [UserSlot: PersonRef], engine: @escaping EngineLookup, storage: any AppStorage, settings: (any SettingsStore)?) throws(Reason) {
        self.database = database
        self.store = store
        self.player = player.id
        person = player.person
        slot = player.slot
        rows = SaveRows(of: player.person)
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

    func ready(_ title: TitleID) async throws(Reason) -> GameEngine {
        try await firstHolder()
        let game = try await engine(title)
        try await separate(title, game)
        return game
    }

    func ready(_ title: TitleID, for part: SavePart) async throws(Reason) -> GameEngine {
        let game = try await ready(title)
        if part == .device { try await hold(title, for: rows, game) }
        return game
    }

    func hold(_ title: TitleID, for holder: SaveRows, _ game: GameEngine) async throws(Reason) {
        let first = try await firstHolder()
        guard try await reading(store, { db in try SavesTables.isSeparated(title, in: db) }) else { return }
        try await game.runtime.holdDeviceSave(of: title, for: holder.person, first: first.person)
    }

    @discardableResult
    func firstHolder() async throws(Reason) -> SaveRows {
        if let first = try await reading(store, { db in try SaveRows.first(in: db) }) { return first }
        let first = SaveRows(of: try await people()[.primary])
        return try await writing(store) { db in try SaveRows.setFirst(first, in: db) }
    }

    func kinds(of title: TitleID, _ game: GameEngine) async throws(Reason) -> Set<SaveKind> {
        if let build = game.build { return await game.runtime.saveKinds(of: build) }
        let known = try await reading(store) { db in try SavesTables.kinds(of: title, in: db) }
        return known.isEmpty ? [.player] : known
    }

    public func parts(of title: TitleID, for slot: UserSlot) async -> [SavePart] {
        let kinds = await Self.log.attempt("read-kinds title=\(title.rawValue)") { try await self.kinds(of: title, try await ready(title)) } ?? [.player]
        return SaveKind.allCases.filter(kinds.contains).map { SavePart($0, of: slot) }
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason) {
        let game = try await ready(title)
        let part = try await kinds(of: title, game) == [.device] ? .device : commit.part
        let id = SaveLineageEntry.commitID(session: session, part: commit.part, number: commit.number)
        let rows = try await reading(store) { [rows] db in try SavesTables.lastPlayed(title, in: db).map(SaveRows.init(holder:)) ?? rows }
        let peer = part == .device && rows.holder != self.rows.holder ? nil : peer, device = device
        let done = try await writing(store) { db in
            if let kept = try rows.isKept(id, of: part, in: db) { return kept }
            let parent = try rows.currentEntry(of: title, part: part, in: db)
            try rows.insert(.played(commit, as: part, after: parent, of: title, session: session, gameBuild: gameBuild, device: device, peer: peer), in: db)
            return false
        }
        await appendWaiting()
        guard !done else { return }
        do throws(Reason) {
            try await keep(.commit, of: title, part: part, number: commit.number, digest: commit.digest, gameBuild: gameBuild, at: commit.at, entry: id, in: rows) { target throws(Reason) in
                try await game.runtime.snapshotSave(of: title, part: commit.part, commit: commit.number, to: target)
            }
        } catch {
            guard error == .notFound else { throw error }
        }
        try await writing(store) { db in try rows.setKept(id, of: part, in: db) }
        await trim(title, part, in: rows)
        hub.send(.committed(title, commit))
    }

    public func sendWaiting() async {
        for (title, part) in await waitingParts() { await send(title, part) }
    }

    public func sendWaiting(of title: TitleID) async {
        for (known, part) in await waitingParts() where known == title { await send(title, part) }
    }

    private func waitingParts() async -> [(TitleID, SavePart)] {
        await Self.log.attempt("first-holder") { try await firstHolder() }
        await appendWaiting()
        return await Self.log.attempt("read-parts") { try await reading(store) { [rows] db in try rows.parts(in: db) } } ?? []
    }

    func send(_ title: TitleID, _ part: SavePart) async {
        guard let cloud, case .available = await cloud.status() else { return }
        do throws(Reason) {
            guard try await owner(of: part) != nil else { return }
            let game = try await ready(title, for: part)
            let place = try await place(of: title, in: cloud)
            try await cloud.download(title, at: place)
            try await claimDeviceSave(title, game, cloud, into: place)
            try await separateCloud(title, game, cloud, into: place)
            await appendWaiting()
            let history = try await lineage(of: title, part: part, isConnected: true)
            let report = try await game.runtime.saveReport(of: title, part: part, cloud: place)
            let leftOpen = try await reading(store) { [rows] db in try rows.leftOpen(of: title, part: part, in: db) }
            let heads = history.heads(without: leftOpen, here: [report.local?.digest, report.cloud?.digest])
            guard history.isWhole, !heads.areApart, let tip = heads.first, try await isAppended(title, part) else { return }
            guard !report.isCloudDamaged, let local = report.local, local.digest == tip.digest, report.cloud?.digest != local.digest else { return }
            if let there = report.cloud?.digest, !history.isOnPath(there, to: tip) { return }
            if try await !game.runtime.sendSave(of: title, part: part, cloud: place) {
                Self.log.problem("send title=\(title.rawValue) part=\(part.rawValue) reason=not-taken")
            }
        } catch {
            Self.log.problem("send title=\(title.rawValue) reason=\(error.code)")
        }
    }

    public nonisolated func changes() -> AsyncStream<SaveChange> {
        let own = hub.subscribe()
        guard let cloud else { return own }
        let inCloud = cloud.changes()
        let (changes, continuation) = AsyncStream.makeStream(of: SaveChange.self, bufferingPolicy: .bufferingNewest(64))
        let following = Task {
            await withTaskGroup { group in
                group.addTask { for await change in own { continuation.yield(change) } }
                group.addTask { for await title in inCloud { continuation.yield(.changed(title)) } }
            }
        }
        continuation.onTermination = { _ in following.cancel() }
        return changes
    }

    public func lineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage {
        try await lineage(of: title, part: part, isConnected: false)
    }

    /// Throws when the cloud is there and its part can't be read, since a history without the other
    /// devices would hide a fork. While the cloud's saves are being compared or replaced
    /// (`isConnected`) it is an error too that the cloud has gone meanwhile.
    func lineage(of title: TitleID, part: SavePart, isConnected: Bool) async throws(Reason) -> SaveLineage {
        try await firstHolder()
        var shared = SaveLineage([])
        if let cloud, let owner = try await owner(of: part) {
            switch await cloud.status() {
            case .available:
                shared = try await cloud.lineage(of: title, owner: owner, as: part)
                guard isConnected else { break }
                if shared.damaged.contains(device), !beyondMending.contains(title) {
                    guard await Self.log.attempt("mend title=\(title.rawValue)", { try await mend(title, in: cloud) }) != nil else { break }
                    shared = try await cloud.lineage(of: title, owner: owner, as: part)
                    if shared.damaged.contains(device) { beyondMending.insert(title) }
                } else if try await appendLost(of: title, part: part, to: shared, of: owner.whose) {
                    shared = try await cloud.lineage(of: title, owner: owner, as: part)
                }
            case .unavailable(let reason) where isConnected: throw reason
            case .signedOut where isConnected: throw .cloudUnavailable
            case .signedOut, .unavailable: break
            }
        }
        return try await lineage(of: title, part: part, sharing: shared)
    }

    /// Writes this device's part of the shared history again from its own table, which has all of it.
    private func mend(_ title: TitleID, in cloud: any SaveCloud) async throws(Reason) {
        Self.log.problem("history damaged title=\(title.rawValue)")
        let people = try await people()
        try await writing(store) { db in try SavesTables.appendAgain(title, people: people, in: db) }
        try await cloud.mend(title, by: device)
        await appendWaiting()
    }

    /// An older copy of this device's file may have come back, or the whole folder may be new. What
    /// went to another person's history, before the player had this identity, isn't missing here.
    private func appendLost(of title: TitleID, part: SavePart, to shared: SaveLineage, of person: PersonRef) async throws(Reason) -> Bool {
        let there = Set(shared.entries.map(\.id))
        let sent = try await reading(store) { [rows] db in try rows.appended(of: title, part: part, in: db) }
        let lost = sent.filter { $0.value == person && !there.contains($0.key) }.keys
        let unnamed = sent.filter { $0.value == nil && there.contains($0.key) }.keys
        guard !lost.isEmpty || !unnamed.isEmpty else { return false }
        try await writing(store) { [rows] db in
            for entry in unnamed { try rows.setAppended(entry, of: part, for: person, in: db) }
            for entry in lost { try rows.appendAgain(entry, of: part, in: db) }
        }
        guard !lost.isEmpty else { return false }
        Self.log.problem("history incomplete title=\(title.rawValue) part=\(part.rawValue) entries=\(lost.count)")
        await appendWaiting()
        return true
    }

    func knownLineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage {
        do throws(Reason) {
            return try await lineage(of: title, part: part)
        } catch {
            Self.log.problem("cloud lineage title=\(title.rawValue) reason=\(error.code)")
            return try await lineage(of: title, part: part, sharing: SaveLineage([]))
        }
    }

    private func lineage(of title: TitleID, part: SavePart, sharing shared: SaveLineage) async throws(Reason) -> SaveLineage {
        let own = try await reading(store) { [rows] db in try rows.entries(of: title, part: part, in: db) }
        var seen: Set<String> = []
        return SaveLineage((shared.entries + own).filter { seen.insert($0.id).inserted }, damaged: shared.damaged)
    }

    func owner(of part: SavePart) async throws(Reason) -> SaveOwner? {
        switch part {
        case .player(let slot): try await people()[slot].map(SaveOwner.person)
        case .device: person.map(SaveOwner.device)
        }
    }

    func place(of title: TitleID, in cloud: any SaveCloud) async throws(Reason) -> SaveCloudPlace {
        try await cloud.place(of: title, people: try await people(), device: person)
    }

    private func isAppended(_ title: TitleID, _ part: SavePart) async throws(Reason) -> Bool {
        try await !reading(store) { [rows] db in try rows.unappended(in: db) }.contains { $0.title == title && $0.part == part }
    }

    func appendWaiting() async {
        guard let cloud, case .available = await cloud.status() else { return }
        let waiting = await Self.log.attempt("read-unappended") { try await reading(store) { [rows] db in try rows.unappended(in: db) } } ?? []
        var stuck: Set<TitleID> = []
        for entry in waiting where !stuck.contains(entry.title) {
            let whose: PersonRef
            do throws(Reason) {
                guard let owner = try await owner(of: entry.part) else { continue }
                try await cloud.append(entry, owner: owner, by: device)
                whose = owner.whose
            } catch {
                Self.log.problem("lineage title=\(entry.title.rawValue) reason=\(error.code)")
                stuck.insert(entry.title)
                continue
            }
            await Self.log.attempt("mark-appended") {
                try await writing(store) { [rows] db in try rows.setAppended(entry.id, of: entry.part, for: whose, in: db) }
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
