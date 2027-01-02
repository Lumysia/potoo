#if canImport(Darwin)
import BurrowAssembly
import BurrowCore
import Foundation
import GRDB
import PotooAppModel
import PotooBuildFolder
import PotooICloud
import PotooInstall
import PotooInterface
import PotooLibrary
#if os(macOS)
import PotooMacHost
#endif
import PotooPlayers
import PotooSaveSync
import PotooSystem
import PotooVoice
import PotooWorkshop

struct DeviceParts: Sendable {
    let root: URL
    let deviceClass: DeviceClass
    let iCloudContainer: String?
    let hasICloud: Bool
    let platforms: GamePlatforms
    let linked: EngineSet
    let engines: EngineRegistry
    let device: DeviceInfo
    let storage: LiveStorage
    let system: SystemServices
    let folders: FolderBuildClient
    /// Nil in a copy whose engines take no picked files.
    let picked: PickedGames?
    let library: DatabaseQueue
    let installs: DatabaseQueue
    let saves: DatabaseQueue
    let workshop: WorkshopModule
    let workshopKinds: Registry<WorkshopKind>
    let players: PlayersModule

    var overlays: [any LaunchOverlays] {
        let all: [(any LaunchOverlays)?] = [workshop, linked.cheats, linked.amiibo]
        return all.compactMap { $0 }
    }

    var onDevice: [any DeviceHost] {
        let all: [(any DeviceHost)?] = [folders, picked]
        return all.compactMap { $0 }
    }

    var installed: InstalledBuilds {
        InstalledBuilds(database: installs, storage: storage, device: device)
    }
}

public enum Assembly {
    public typealias LinkedEngines = (EnginePlace) -> EngineSet

    public static func live(root: URL, deviceClass: DeviceClass, engines: LinkedEngines, hasICloud: Bool, iCloudContainer: String? = nil, firstPlayerName: String, pictures: any PlayerPictures, calls: (any SystemCalls)? = nil) throws(Reason) -> any PlayerStacks {
        let cleared = data(root: root).startAfresh()
        let log = LiveLog(folder: caches(root: root).appendingPathComponent("logs", isDirectory: true), subsystem: Bundle.main.bundleIdentifier ?? "potoo")
        Log.send(to: log)
        BurrowLog.send(to: BurrowLines(log: log))
        if !cleared.isEmpty { Log("startup").note("keychain items of an earlier install cleared: \(cleared.count)") }
        #if os(macOS)
        Task { await LocalBuildHost(of: .potoo).registerUpdatedProgram() }
        #endif
        return LiveStacks(device: try device(root: root, deviceClass: deviceClass, engines: engines, hasICloud: hasICloud, iCloudContainer: iCloudContainer, firstPlayerName: firstPlayerName, pictures: pictures, calls: calls))
    }

    nonisolated static func data(root: URL) -> LiveDeviceData {
        #if os(macOS)
        let library: URL? = URL.libraryDirectory
        let standby: (any Standby)? = LiveStandby()
        #else
        let library: URL? = nil
        let standby: (any Standby)? = nil
        #endif
        let keychain = KeychainLeftovers(items: SystemKeychainItems(), bundle: Bundle.main.bundleIdentifier ?? AppBundle.identifier)
        return LiveDeviceData(root: root, library: library, keychain: keychain, standby: standby)
    }

    public static func open(root: URL, deviceClass: DeviceClass, engines: LinkedEngines, hasICloud: Bool, firstPlayerName: String) async throws(Reason) -> OpenedApp {
        let device = try device(root: root, deviceClass: deviceClass, engines: engines, hasICloud: hasICloud, iCloudContainer: nil, firstPlayerName: firstPlayerName, pictures: NoPlayerPictures())
        return try OpenedApp.open(try await device.players.active(), on: device, running: try await RunningDevice(device))
    }

    static func device(root: URL, deviceClass: DeviceClass, engines: LinkedEngines, hasICloud: Bool, iCloudContainer: String?, firstPlayerName: String, pictures: any PlayerPictures, calls: (any SystemCalls)? = nil) throws(Reason) -> DeviceParts {
        let shared = ICloudSharedFiles(container: iCloudContainer, local: console(root: root))
        let linked = engines(EnginePlace(root: root, caches: caches(root: root), screenshots: screenshots, history: HistoryWriter(ICloudFiles()), files: shared))
        let storage = try LiveStorage(root: root)
        let device = try LiveDeviceStatus.info(deviceClass: deviceClass, idFile: root.appendingPathComponent("device-id"))
        #if os(macOS)
        let standby: (any Standby)? = LiveStandby()
        #else
        let standby: (any Standby)? = nil
        #endif
        let notifier = LiveNotifier()
        let system = SystemServices(storage: storage, notifier: notifier, device: LiveDeviceStatus(device: device), controllers: LiveControllers(), pictures: pictures, photos: LivePlayerPhotos(storage: storage), owner: LiveOwnerCheck(), calls: calls, standby: standby, permissions: permissions(notifier) + linked.permissions)
        let databases = root.appendingPathComponent("Databases", isDirectory: true)
        try LibraryMerge.run(device: databases.appendingPathComponent("library.sqlite"), players: PlayerPlace.libraries(in: root))
        let workshopKinds = try Registry(WorkshopKind.standard)
        let installs = try database("install", in: databases)
        let installed = InstalledBuilds(database: installs, storage: storage, device: device)
        return DeviceParts(
            root: root,
            deviceClass: deviceClass,
            iCloudContainer: iCloudContainer,
            hasICloud: hasICloud,
            platforms: try GamePlatforms(linked.platforms),
            linked: linked,
            engines: try EngineRegistry(linked.engines),
            device: device,
            storage: storage,
            system: system,
            folders: try FolderBuildClient(folder: buildFolders(root: root), state: root.appendingPathComponent("build-folder-requests.json")),
            picked: linked.preparers.isEmpty ? nil : PickedGames(folder: root.appendingPathComponent("Picked", isDirectory: true), preparers: linked.preparers, device: device) { title async throws(Reason) in try await installed.current(of: title) },
            library: try database("library", in: databases),
            installs: installs,
            saves: try database("saves", in: databases),
            workshop: WorkshopModule(folder: mods(root: root), scratch: caches(root: root).appendingPathComponent("mods", isDirectory: true), layouts: linked.mods, kinds: workshopKinds, platform: deviceClass.platform),
            workshopKinds: workshopKinds,
            players: try PlayersModule(database: try database("players", in: databases), firstName: firstPlayerName)
        )
    }

    private static func permissions(_ notifier: any Notifier) -> [Permission] {
        #if os(iOS)
        [.notifications(of: notifier), .localNetwork, .microphone, .camera, .faceID]
        #else
        [.notifications(of: notifier), .localNetwork, .microphone, .screenRecording, .openAtLogin]
        #endif
    }

    public static func buildFolders(root: URL) -> URL {
        #if os(iOS)
        URL.documentsDirectory.appendingPathComponent("Builds", isDirectory: true)
        #else
        root.appendingPathComponent("Builds", isDirectory: true)
        #endif
    }

    public static func mods(root: URL) -> URL {
        #if os(iOS)
        URL.documentsDirectory.appendingPathComponent("Mods", isDirectory: true)
        #else
        root.appendingPathComponent("Mods", isDirectory: true)
        #endif
    }

    public static func importFolder(root: URL) -> URL {
        #if os(iOS)
        URL.documentsDirectory.appendingPathComponent("Import", isDirectory: true)
        #else
        root.appendingPathComponent("Import", isDirectory: true)
        #endif
    }

    static func console(root: URL) -> URL {
        root.appendingPathComponent("Console", isDirectory: true)
    }

    static var screenshots: URL? {
        #if os(macOS)
        return URL.picturesDirectory.appendingPathComponent("Potoo", isDirectory: true)
        #else
        return nil
        #endif
    }

    static func caches(root: URL) -> URL {
        root.appendingPathComponent("Caches", isDirectory: true)
    }

    public static var defaultRoot: URL { HostApp.potoo.folder }

    static func database(_ name: String, in folder: URL) throws(Reason) -> DatabaseQueue {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try DatabaseQueue(path: folder.appendingPathComponent("\(name).sqlite").path)
        } catch {
            throw Reason(error)
        }
    }
}

actor LiveStacks: PlayerStacks {
    nonisolated let device: DeviceParts
    nonisolated let players: any Players
    nonisolated let photos: any PlayerPhotos
    nonisolated let owner: any OwnerCheck
    nonisolated let games: any GamesStorage
    nonisolated let data: any DeviceData
    nonisolated var thisMac: (any ThisMacHost)? {
        #if os(macOS)
        LocalBuildHost(of: .potoo)
        #else
        nil
        #endif
    }
    private let unfinished: UnfinishedPlayer
    private var running: RunningDevice?
    private var isSettled = false

    init(device: DeviceParts) {
        unfinished = UnfinishedPlayer(root: device.root)
        self.device = device
        players = device.players
        photos = device.system.photos
        owner = device.system.owner
        games = LiveGamesStorage(storage: device.storage)
        data = Assembly.data(root: device.root)
    }

    func open(_ player: Player) async throws(Reason) -> OpenedPlayer {
        if !isSettled {
            isSettled = true
            do throws(Reason) {
                try Assembly.data(root: device.root).finish()
            } catch {
                Log("startup").problem("removed data kept: \(error.logged)")
            }
            do throws(Reason) {
                try await settleUnfinished()
            } catch {
                Log("startup").problem("unfinished player kept: \(error.logged)")
            }
        }
        let running: RunningDevice
        if let current = self.running {
            running = current
        } else {
            running = try await RunningDevice(device)
            self.running = running
        }
        return try await opening(player, on: running)
    }

    func setUp(_ player: PlayerID) async throws(Reason) -> any Setup {
        try await settleUnfinished()
        try unfinished.note(player)
        let configuration = await BurrowPlace.configuration(PlayerPlace(root: device.root, player: player), storage: device.storage)
        let opened: Opened
        do {
            opened = try await Burrow.open(configuration)
        } catch {
            throw Reason(error)
        }
        switch opened {
        case .needsSetup(let setup):
            return setup
        case .ready(let burrow):
            await burrow.close()
            throw .unexpected
        }
    }

    private func settleUnfinished() async throws(Reason) {
        try await unfinished.settle(players: players) { player throws(Reason) in
            _ = try await forget(player)
            try await erase(player)
        }
    }

    func rest() async {
        await running?.stop()
        running = nil
    }

    @MainActor
    private func opening(_ player: Player, on running: RunningDevice) async throws(Reason) -> OpenedPlayer {
        let log = Log("startup")
        var step = ContinuousClock.now
        let done = { (name: String) in
            log.note("step=\(name) ms=\((ContinuousClock.now - step).milliseconds)")
            step = .now
        }
        let app = try OpenedApp.open(player, on: device, running: running)
        done("stores")
        await app.registerModuleSettings()
        done("settings")
        let kept = await running.downloads.enter(player.id)
        done("installer")
        await app.sessions.settleUnfinished()
        done("sessions")
        let saves = app.saves
        let sending = Task { await saves.sendWaiting() }
        let playing = Task { [voice = app.voice, changes = app.sessions.changes()] in
            for await change in changes { if case .started = change { await voice.gameStarted() } }
        }
        let sharing = Task { [sharing = app.sharing] in await sharing.follow() }
        let following = [sending, playing, sharing, EngineSettings.follow(installer: app.installer, engines: device.engines, settings: app.settings)]
        let configuration = await BurrowPlace.configuration(PlayerPlace(root: device.root, player: player.id), storage: device.storage)
        let online = BurrowOpening { () async throws(Reason) in
            let connected = try await Self.connected(kept, or: configuration, to: app)
            return connected
        }
        if player.person == nil {
            await online.settled()
            if let reason = online.failure {
                await app.close(following: following, keepingDownloads: true)
                throw reason
            }
        }
        return OpenedPlayer(services: app.services(burrow: online, players: device.players)) { keepingDownloads in
            await online.end()
            await app.close(following: following, keepingDownloads: keepingDownloads)
        }
    }

    /// Opens the player's Burrow unless it stayed open for downloads, and hands it to the modules.
    @concurrent
    private static func connected(_ kept: Burrow?, or configuration: BurrowConfiguration, to app: OpenedApp) async throws(Reason) -> Opened {
        let log = Log("startup")
        var step = ContinuousClock.now
        var opened: Opened?
        do {
            let ready: Opened
            if let kept { ready = .ready(kept) } else { ready = try await Burrow.open(configuration) }
            opened = ready
            log.note("step=burrow ms=\((ContinuousClock.now - step).milliseconds)")
            step = .now
            let connected = try await BurrowConnection.connecting(ready, with: app.connect)
            log.note("step=connect ms=\((ContinuousClock.now - step).milliseconds)")
            return connected
        } catch {
            log.problem("step=\(opened == nil ? "burrow" : "connect") reason=\(Reason(error).logged) ms=\((ContinuousClock.now - step).milliseconds)")
            if kept == nil, case .ready(let burrow)? = opened { await burrow.close() }
            throw Reason(error)
        }
    }

    func forget(_ player: PlayerID) async throws(Reason) -> Bool {
        await running?.downloads.end(player)
        let configuration = await BurrowPlace.configuration(PlayerPlace(root: device.root, player: player), storage: device.storage)
        do {
            return try Burrow.forget(configuration)
        } catch .notAllowed {
            throw .keeperHasDevices
        } catch {
            throw Reason.unexpected.with(["burrow": String(describing: error)])
        }
    }

    func eraseSaves(of player: Player) async throws(Reason) {
        try await OpenedApp.eraseSaves(of: player, on: device)
    }

    func erase(_ player: PlayerID) async throws(Reason) {
        try PlayerPlace(root: device.root, player: player).erase()
    }
}

private struct BurrowLines: BurrowLogSink {
    let log: LiveLog

    func write(area: String, line: String, problem: Bool) {
        log.write(area: area, line: line, problem: problem)
    }
}

#endif
