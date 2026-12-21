import struct BurrowCore.AppData
import Foundation
import GRDB
import PotooInterface

/// Games on this device, from "not prepared" to "playable". The play choice comes from the
/// library, the per-device intent is a personal record, and each concrete request is fixed once
/// made. Downloads land beside the chunk store and are verified before they join it; switching to
/// a new build is one transaction, and the last build that reached a first frame stays until the
/// new one does too.
///
/// Every decision about a game (prepare, cancel, delete, a withdrawal from another device, a
/// reclaim, a first launch, a switch) runs alone for that game: it reads what it decides on and
/// commits in the same turn, so nothing it acts on can change underneath it. Long work (a build,
/// a download, a repair) runs outside that turn and commits only if the decision that started it
/// still stands, named by its request.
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
    let thisMacChunks: (any ThisMacChunks)?
    let minimumOS: OSVersion
    let now: @Sendable () -> Date
    let announceCableWants: (@Sendable () -> Void)?
    let hub = EventHub<TitleID>()
    let log = Log("install")

    var turns = SerialChains<TitleID>()
    var placements = SerialChains<BuildRequestID>()
    var preparations: [TitleID: Task<Void, Never>] = [:]
    var restores: [TitleID: Task<Void, Never>] = [:]
    var rollbacks: [TitleID: Task<Void, Never>] = [:]
    var phases: [TitleID: Phase] = [:]
    var downloads: [TitleID: DownloadProgress] = [:]
    var rateTicker: Task<Void, Never>?
    var transfers: [Digest: Task<Void, any Error>] = [:]
    var transferWaiters: [Digest: Set<UUID>] = [:]
    var reservations: [String: Reservation] = [:]
    var cableFrom: [Digest: Int64] = [:]
    var placing: Set<BuildRequestID> = []
    var filesEpoch = 0
    var listeners: [Task<Void, Never>] = []
    var burrow: AppData?
    var pumping = false
    var pumpAgain = false
    var reporting = false
    var reportAgain = false
    var absorbing = false
    var absorbAgain = false
    var joining = false
    var joinAgain = false
    var folderOpen = false

    /// A build whose code signature ends sooner than this isn't switched to; the host signs again.
    public static let signatureMargin: TimeInterval = 3 * 86_400

    public init(
        database: any DatabaseWriter,
        device: DeviceInfo,
        library: any GameLibrary,
        client: any BuildServiceClient,
        engines: EngineRegistry,
        storage: any AppStorage,
        workshopKinds: Registry<WorkshopKind>,
        workshop: (any Workshop)? = nil,
        thisMacChunks: (any ThisMacChunks)? = nil,
        minimumOS: OSVersion = OSVersion(26),
        volumes: URL = FolderPresence.volumes,
        now: @escaping @Sendable () -> Date = Date.init,
        announceCableWants: (@Sendable () -> Void)? = nil
    ) throws(Reason) {
        self.database = database
        self.folder = InstallFolder(root: storage.folder(.installs), volumes: volumes)
        self.device = device
        self.library = library
        self.client = client
        self.engines = engines
        self.storage = storage
        self.workshopKinds = workshopKinds
        self.workshop = workshop
        self.thisMacChunks = thisMacChunks
        self.minimumOS = minimumOS
        self.now = now
        self.announceCableWants = announceCableWants
        do {
            try InstallTables.migrator.migrate(database)
        } catch {
            throw Reason(error)
        }
    }

    /// Follows the library, settles every game against the latest play choice, resumes what was
    /// under way and repairs builds whose files went missing. Call once at startup, before any
    /// session runs; archives waiting to join their builds are laid out after it returns. While
    /// the games' drive isn't connected only the records are followed; the rest waits for
    /// `drivesChanged()`.
    public func start() async {
        await recordVersionNumbers()
        let changes = library.changes()
        listeners.append(Task { [weak self] in
            for await change in changes {
                guard case .choice(let title) = change else { continue }
                await self?.recheck(title)
            }
        })
        let catalogs = client.changes()
        listeners.append(Task { [weak self] in
            for await change in catalogs {
                guard case .catalog(let host) = change else { continue }
                await self?.catalogChanged(host)
            }
        })
        let pipelines = client.pipelineUpdates()
        listeners.append(Task { [weak self] in
            for await update in pipelines {
                guard case .ready(let request, let chunk) = update else { continue }
                await self?.archiveArrived(chunk, for: request)
            }
        })
        await openFolder()
        pumpRecords()
    }

    /// Call when a drive was connected or ejected; the startup work on the files runs once the
    /// games' drive is there.
    public func drivesChanged() async {
        await openFolder()
        for title in await knownTitles() { hub.send(title) }
    }

    private func openFolder() async {
        guard !folderOpen else { return }
        do throws(Reason) {
            try folder.available()
        } catch {
            log.problem("phase=location-unavailable reason=\(error.logged)")
            return
        }
        folderOpen = true
        for title in await knownTitles() {
            await settle(title)
        }
        await collect()
        await clearPendingCaches()
        listeners.append(Task { [weak self] in await self?.joinArchives() })
        listeners.append(Task(priority: .utility) { [weak self] in
            await self?.shareWithThisMac()
            await self?.relink()
        })
        pumpHeld()
    }

    /// Stops every task this installer runs; for an app shutting down and for tests.
    public func stop() {
        for task in Array(preparations.values) + Array(restores.values) + Array(rollbacks.values) + listeners + [rateTicker].compactMap({ $0 }) {
            task.cancel()
        }
        rateTicker = nil
        for transfer in transfers.values {
            transfer.cancel()
        }
        preparations = [:]
        restores = [:]
        rollbacks = [:]
        listeners = []
        hub.finish()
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
        let intent = InstallIntent(device: target ?? device.id, title: title, wanted: true, at: now())
        let effects = try await turn(title) { () async throws(Reason) -> Effects in
            try await self.write { db in try InstallTables.writeIntent(intent, db) }
            guard intent.device == self.device.id else { return Effects() }
            return await self.begin(title)
        }
        await apply(effects, to: title)
    }

    /// Stops preparing. A game with nothing installed yet is no longer wanted on this device, so
    /// it isn't prepared again at the next start; an update just stops, the installed build stays.
    public func allowRelay(_ title: TitleID) async {
        guard let request = try? await database.read({ db in try InstallTables.preparation(title, db)?.request.id }) else { return }
        await client.allowRelay(for: request)
    }

    public func cancel(_ title: TitleID) async {
        let withdrawn = InstallIntent(device: device.id, title: title, wanted: false, at: now())
        let effects = try? await turn(title) { () async throws(Reason) -> Effects in
            self.stopWork(on: title)
            let stopped = try await self.transact { db in
                let preparation = try InstallTables.preparation(title, db)
                try InstallTables.deletePreparation(title, db)
                if try InstallTables.record(title, db) == nil, try InstallTables.intent(withdrawn.recordKey, db)?.wanted == true {
                    try InstallTables.writeIntent(withdrawn, db)
                }
                return preparation
            }
            return Effects(cancel: stopped.flatMap { $0.isRunning ? $0.request.id : nil })
        }
        await apply(effects ?? Effects(), to: title)
    }

    public func delete(_ title: TitleID) async throws(Reason) {
        let withdrawn = InstallIntent(device: device.id, title: title, wanted: false, at: now())
        let effects = try await turn(title) { () async throws(Reason) -> Effects in
            self.stopWork(on: title)
            let stopped = try await self.transact { db in
                try InstallTables.writeIntent(withdrawn, db)
                return try Self.forget(title, db)
            }
            return Effects(cancel: stopped, collect: true)
        }
        await apply(effects, to: title)
        do {
            try await clearCache(of: title)
        } catch {
            try? await write { db in try InstallTables.setCacheClear(title, true, db) }
        }
    }

    public func verify(_ title: TitleID) async throws(Reason) {
        try await restore(title, checkingStore: true)
    }

    /// Goes back to the fallback, repairing it first if its files went missing; if it can't be
    /// made whole, the current build stays and the reason is thrown.
    public func rollBack(_ title: TitleID) async throws(Reason) {
        let stored = try await transact { db in try InstallTables.record(title, db) }
        guard let fallback = stored?.fallback else { throw .noFallback }
        if !isWhole(fallback) {
            try await restoreBuild(fallback, checkingStore: false)
        }
        let effects = try await turn(title) { () async throws(Reason) -> Effects in
            try await self.write { db in
                var record = try InstallTables.recordOrEmpty(title, db)
                guard record.fallback == fallback else { throw Reason.notFound }
                record.rollBack(recording: nil)
                try InstallTables.save(record, db)
            }
            self.rollbacks.removeValue(forKey: title)?.cancel()
            return Effects(collect: true)
        }
        await apply(effects, to: title)
    }

    /// A playable first launch drops the fallback. A failed one rolls back to it at once when it
    /// is whole; otherwise the failed build stays launchable while the fallback is repaired, and
    /// the rollback happens once it is.
    public func firstLaunchEnded(_ title: TitleID, request: BuildRequestID, playable: Bool) async {
        let effects = try? await turn(title) { () async throws(Reason) -> Effects in
            let stored = try await self.transact { db in try InstallTables.record(title, db) }
            guard var record = stored, record.current?.request == request, record.awaitingFirstLaunch else { return Effects() }
            if playable {
                record.awaitingFirstLaunch = false
                record.fallback = nil
                record.pendingRollback = nil
            } else if let fallback = record.fallback {
                if self.isWhole(fallback) {
                    record.rollBack(recording: .firstLaunchFailed)
                } else {
                    record.pendingRollback = .firstLaunchFailed
                }
            } else {
                return Effects()
            }
            let decided = record
            try await self.write { db in try InstallTables.save(decided, db) }
            if record.pendingRollback == nil {
                self.rollbacks.removeValue(forKey: title)?.cancel()
            }
            return Effects(collect: record.pendingRollback == nil, rollback: record.pendingRollback != nil)
        }
        await apply(effects ?? Effects(), to: title)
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
            if let unavailable = folder.unavailable {
                blocked = unavailable
            } else {
                blocked = await blocker(of: current)
            }
        }
        var updateAvailable = false
        if let made = record?.current?.artifact.engineCommit, preparation?.isRunning != true, let choice = await library.choice(for: title),
           let catalog = await client.catalog(of: choice.host) {
            updateAvailable = catalog.engineCommit != made
        }
        return InstallState(
            title: title,
            current: current,
            awaitingFirstLaunch: record?.awaitingFirstLaunch ?? false,
            fallback: record?.fallback.map { folder.installed($0, on: device) },
            preparation: phases[title]?.preparation ?? (preparation?.failure ?? record?.rolledBack).map { .failed($0) },
            blocked: blocked,
            updateAvailable: updateAvailable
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

    /// Runs `change` in one write transaction and returns what it decided.
    func transact<Value: Sendable>(_ change: @escaping @Sendable (Database) throws -> Value) async throws(Reason) -> Value {
        do {
            return try await database.write(change)
        } catch {
            throw Reason(error)
        }
    }

    func isWhole(_ record: InstallRecord) -> Bool {
        record.builds.allSatisfy(isWhole)
    }

    func isWhole(_ build: InstallRecord.Build) -> Bool {
        folder.hasBuild(build.request) && build.chunks(for: device).allSatisfy { folder.has($0.digest) }
    }

    /// Drops everything this device keeps about a game except the intent, and returns the
    /// request that was still running, if any.
    static func forget(_ title: TitleID, _ db: Database) throws -> BuildRequestID? {
        let preparation = try InstallTables.preparation(title, db)
        try InstallTables.save(InstallRecord(title: title), db)
        try InstallTables.deletePreparation(title, db)
        try InstallTables.setCursor(nil, for: title, db)
        return preparation.flatMap { $0.isRunning ? $0.request.id : nil }
    }
}
