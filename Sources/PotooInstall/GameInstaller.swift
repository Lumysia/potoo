import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import Foundation
import GRDB
import PotooInterface

/// Games on this device, from "not prepared" to "playable". The play choice comes from the
/// library, the per-device intent is a personal record, and each concrete request is fixed once
/// made. Downloads land beside the chunk store and are verified before they join it; switching to
/// a new build is one transaction, and the last build that reached a first frame stays until the
/// new one does too.
public actor GameInstaller: Installer {
    let database: any DatabaseWriter
    let folder: InstallFolder
    let device: DeviceInfo
    let library: any GameLibrary
    let client: any BuildServiceClient
    let engines: EngineRegistry
    let storage: any AppStorage
    let workshopKinds: Registry<WorkshopKind>
    let workshop: (any Workshop)?
    let minimumOS: OSVersion
    let now: @Sendable () -> Date
    let hub = EventHub<TitleID>()
    var phases: [TitleID: InstallState.Preparation] = [:]
    var downloads: [TitleID: DownloadProgress] = [:]
    var tasks: [TitleID: Task<Void, Never>] = [:]
    var repairs: [TitleID: Task<Void, Never>] = [:]
    var listeners: [Task<Void, Never>] = []
    var burrow: AppData?
    var pumping = false
    var pumpAgain = false

    /// A build whose code signature ends sooner than this isn't switched to; the host signs again.
    public static let signatureMargin: TimeInterval = 3 * 86_400

    /// Space kept free beyond what a download needs, so the device never fills to the last byte.
    public static let reserve: Int64 = 512 * 1024 * 1024

    public init(
        database: any DatabaseWriter,
        device: DeviceInfo,
        library: any GameLibrary,
        client: any BuildServiceClient,
        engines: EngineRegistry,
        storage: any AppStorage,
        workshopKinds: Registry<WorkshopKind>,
        workshop: (any Workshop)? = nil,
        minimumOS: OSVersion = OSVersion(26),
        now: @escaping @Sendable () -> Date = Date.init
    ) throws(Reason) {
        self.database = database
        self.folder = try InstallFolder(root: storage.folder(.installs))
        self.device = device
        self.library = library
        self.client = client
        self.engines = engines
        self.storage = storage
        self.workshopKinds = workshopKinds
        self.workshop = workshop
        self.minimumOS = minimumOS
        self.now = now
        do {
            try InstallTables.migrator.migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    deinit {
        for task in tasks.values { task.cancel() }
        for repair in repairs.values { repair.cancel() }
        for listener in listeners { listener.cancel() }
    }

    /// Brings the records in line with the files, resumes what was under way and follows the
    /// library from now on. Call once at startup, before any session runs.
    public func start() async {
        await reconcile()
        await collect()
        let resumable = (try? await database.read { db in try InstallTables.preparations(db) }) ?? []
        for preparation in resumable where preparation.failure == nil {
            run(preparation)
        }
        for title in await wantedButMissing() {
            await begin(title)
        }
        let changes = library.changes()
        listeners.append(Task { [weak self] in
            for await change in changes {
                guard case .choice(let title) = change else { continue }
                await self?.choiceChanged(title)
            }
        })
        pumpHeld()
    }

    public func state(of title: TitleID) async -> InstallState {
        let stored = try? await database.read { db in
            (try InstallTables.record(title, db), try InstallTables.preparation(title, db))
        }
        return await state(title, record: stored?.0, preparation: stored?.1)
    }

    public func states() async -> [InstallState] {
        let stored = (try? await database.read { db in (try InstallTables.records(db), try InstallTables.preparations(db)) }) ?? ([], [])
        let titles = Set(stored.0.map(\.title) + stored.1.map(\.title) + phases.keys).sorted()
        var states: [InstallState] = []
        for title in titles {
            states.append(await state(title, record: stored.0.first { $0.title == title }, preparation: stored.1.first { $0.title == title }))
        }
        return states
    }

    public func prepare(_ title: TitleID, on target: DeviceID?) async throws(Reason) {
        let target = target ?? device.id
        let intent = InstallIntent(device: target, title: title, wanted: true, at: now())
        try await write { db in
            try InstallTables.storeIntent(intent, db)
            try InstallTables.outbox.write(intent, in: db)
        }
        pumpRecords()
        if target == device.id {
            await begin(title)
        }
    }

    /// Stops preparing. A game with nothing installed yet is no longer wanted on this device, so
    /// it isn't prepared again at the next start; an update just stops, the installed build stays.
    public func cancel(_ title: TitleID) async {
        tasks.removeValue(forKey: title)?.cancel()
        let withdrawn = InstallIntent(device: device.id, title: title, wanted: false, at: now())
        let preparation = try? await database.write { db in
            let preparation = try InstallTables.preparation(title, db)
            try InstallTables.deletePreparation(title, db)
            if try InstallTables.record(title, db) == nil, try InstallTables.intents(db).contains(where: { $0.recordKey == withdrawn.recordKey && $0.wanted }) {
                try InstallTables.storeIntent(withdrawn, db)
                try InstallTables.outbox.write(withdrawn, in: db)
            }
            return preparation
        }
        if let preparation, preparation.failure == nil {
            try? await client.cancel(preparation.request.id)
        }
        pumpRecords()
        clearPhase(title)
    }

    public func delete(_ title: TitleID) async throws(Reason) {
        await cancel(title)
        let intent = InstallIntent(device: device.id, title: title, wanted: false, at: now())
        try await write { db in
            try InstallTables.storeIntent(intent, db)
            try InstallTables.outbox.write(intent, in: db)
            try Self.forget(title, db)
        }
        pumpRecords()
        await collect()
        hub.send(title)
        pumpHeld()
    }

    public func verify(_ title: TitleID) async throws(Reason) {
        let record = try await read { db in try InstallTables.record(title, db) }
        guard let record else { throw .notInstalled }
        let chunks = Set(record.builds.flatMap { $0.artifact.chunks(for: device) })
        for chunk in chunks.sorted(by: { $0.digest < $1.digest }) {
            guard try await !client.verify(chunk, at: folder.chunk(chunk.digest)) else { continue }
            folder.removeDownload(chunk.digest)
            guard let build = record.builds.first(where: { $0.artifact.chunks.contains(chunk) }) else { continue }
            try await fetch(chunk, of: build.request, for: title)
        }
    }

    public func rollBack(_ title: TitleID) async throws(Reason) {
        try await write { db in
            guard var record = try InstallTables.record(title, db), let fallback = record.fallback else { throw Reason.noFallback }
            record.current = fallback
            record.fallback = nil
            record.awaitingFirstLaunch = false
            try InstallTables.save(record, db)
        }
        await collect()
        hub.send(title)
    }

    public func firstLaunchEnded(_ title: TitleID, request: BuildRequestID, playable: Bool) async {
        let changed = (try? await database.write { db -> Bool in
            guard var record = try InstallTables.record(title, db), let current = record.current, current.request == request, record.awaitingFirstLaunch else { return false }
            record.awaitingFirstLaunch = false
            if playable {
                record.fallback = nil
            } else if let fallback = record.fallback {
                record.current = fallback
                record.fallback = nil
                record.rolledBack = .firstLaunchFailed
            } else {
                record.awaitingFirstLaunch = true
                return false
            }
            try InstallTables.save(record, db)
            try InstallTables.markHeldChanged([current.host], db)
            return true
        }) ?? false
        guard changed else { return }
        await collect()
        hub.send(title)
        pumpHeld()
    }

    public func launchAvailability(of title: TitleID) async -> Availability {
        await state(of: title).launch
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }

    func state(_ title: TitleID, record: InstallRecord?, preparation: PreparationRecord?) async -> InstallState {
        let current = record?.current.map { folder.installed($0, on: device) }
        var blocked: Reason?
        if let current {
            blocked = await blocker(of: current)
        }
        return InstallState(
            title: title,
            current: current,
            awaitingFirstLaunch: record?.awaitingFirstLaunch ?? false,
            fallback: record?.fallback.map { folder.installed($0, on: device) },
            preparation: phases[title] ?? (preparation?.failure ?? record?.rolledBack).map { .failed($0) },
            blocked: blocked
        )
    }

    private func blocker(of build: InstalledBuild) async -> Reason? {
        guard build.files.values.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }), FileManager.default.fileExists(atPath: build.folder.path) else {
            return .damagedFile
        }
        if let expires = build.artifact.signatureExpires, expires <= now() {
            return .signatureExpired
        }
        guard let runtime = try? engines.runtime(for: build) else { return .unknownEngine.with(["engine": build.engine.rawValue]) }
        return await runtime.launchBlocker(of: build, on: device)
    }

    func write(_ change: @escaping @Sendable (Database) throws -> Void) async throws(Reason) {
        do {
            try await database.write(change)
        } catch {
            throw Reason(error)
        }
    }

    func read<Value: Sendable>(_ value: @escaping @Sendable (Database) throws -> Value) async throws(Reason) -> Value {
        do {
            return try await database.read(value)
        } catch {
            throw Reason(error)
        }
    }

    /// Drops everything this device keeps about a game, except the intent.
    static func forget(_ title: TitleID, _ db: Database) throws {
        let hosts = try InstallTables.record(title, db)?.builds.map(\.host) ?? []
        try InstallTables.save(InstallRecord(title: title, awaitingFirstLaunch: false), db)
        try InstallTables.deletePreparation(title, db)
        try InstallTables.setCursor(nil, for: title, db)
        try InstallTables.markHeldChanged(hosts, db)
    }
}
