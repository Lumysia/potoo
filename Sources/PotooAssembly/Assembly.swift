#if canImport(Darwin)
import BurrowAssembly
import BurrowCore
import Foundation
import GRDB
import PotooAppModel
import PotooBuildFolder
import PotooConsole
import PotooICloud
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooNxnative
import PotooPlayers
import PotooSystem
import PotooWorkshop

/// What a device opens once and every player shares: the players themselves, the library and
/// installed games, the engine and its caches, build folders and the system's services.
struct DeviceParts: Sendable {
    let root: URL
    let deviceClass: DeviceClass
    let iCloudContainer: String?
    let engine: NxnativeRuntime
    let engines: EngineRegistry
    let device: DeviceInfo
    let storage: LiveStorage
    let system: SystemServices
    let folders: FolderBuildClient
    let library: DatabaseQueue
    let installs: DatabaseQueue
    let saves: DatabaseQueue
    let workshop: WorkshopModule
    let workshopKinds: Registry<WorkshopKind>
    let players: PlayersModule
    let systemFiles: ConsoleSystemFiles
    let cheats: ConsoleCheats
    let amiibo: ConsoleAmiibo

    var installed: InstalledBuilds {
        InstalledBuilds(database: installs, storage: storage, device: device)
    }
}

public enum Assembly {
    /// Opens the device; each player's part opens through the stacks it returns.
    /// `firstPlayerName` names the player a new device starts with; `pictures` draws players'
    /// pictures the way the app shows them.
    public static func live(root: URL, deviceClass: DeviceClass, iCloudContainer: String? = nil, firstPlayerName: String, pictures: any PlayerPictures) throws(Reason) -> any PlayerStacks {
        let log = LiveLog(folder: caches(root: root).appendingPathComponent("logs", isDirectory: true), subsystem: Bundle.main.bundleIdentifier ?? "potoo")
        Log.send(to: log)
        BurrowLog.send(to: BurrowLines(log: log))
        #if os(macOS)
        Task { await LocalBuildHost.registerUpdatedProgram() }
        #endif
        return LiveStacks(device: try device(root: root, deviceClass: deviceClass, iCloudContainer: iCloudContainer, firstPlayerName: firstPlayerName, pictures: pictures))
    }

    /// The active player's stores without starting anything, for a tool run beside the app.
    public static func open(root: URL, deviceClass: DeviceClass, firstPlayerName: String) async throws(Reason) -> OpenedApp {
        let device = try device(root: root, deviceClass: deviceClass, iCloudContainer: nil, firstPlayerName: firstPlayerName, pictures: NoPlayerPictures())
        let app = try OpenedApp.open(try await device.players.active(), on: device)
        await app.attachWorkshop()
        return app
    }

    static func device(root: URL, deviceClass: DeviceClass, iCloudContainer: String?, firstPlayerName: String, pictures: any PlayerPictures) throws(Reason) -> DeviceParts {
        let storage = try LiveStorage(root: root)
        let device = try LiveDeviceStatus.info(deviceClass: deviceClass, idFile: root.appendingPathComponent("device-id"))
        let system = SystemServices(storage: storage, notifier: LiveNotifier(), device: LiveDeviceStatus(device: device), controllers: LiveControllers(), pictures: pictures, photos: LivePlayerPhotos(storage: storage))
        let databases = root.appendingPathComponent("Databases", isDirectory: true)
        try LibraryMerge.run(device: databases.appendingPathComponent("library.sqlite"), players: PlayerPlace.libraries(in: root))
        let places = NxnativePlaces(root: root.appendingPathComponent("Engine", isDirectory: true), caches: caches(root: root), screenshots: screenshots)
        let engine = NxnativeRuntime(places: places)
        let workshopKinds = try Registry(WorkshopKind.standard)
        let shared = ICloudSharedFiles(container: iCloudContainer, local: console(root: root))
        return DeviceParts(
            root: root,
            deviceClass: deviceClass,
            iCloudContainer: iCloudContainer,
            engine: engine,
            engines: try EngineRegistry([EngineDescriptor(id: engine.engine, name: "nxnative", runtime: engine)]),
            device: device,
            storage: storage,
            system: system,
            folders: try FolderBuildClient(folder: buildFolders(root: root), state: root.appendingPathComponent("build-folder-requests.json")),
            library: try database("library", in: databases),
            installs: try database("install", in: databases),
            saves: try database("saves", in: databases),
            workshop: WorkshopModule(folder: mods(root: root), scratch: caches(root: root).appendingPathComponent("mods", isDirectory: true), layout: ConsoleMods(), kinds: workshopKinds, platform: deviceClass.platform),
            workshopKinds: workshopKinds,
            players: try PlayersModule(database: try database("players", in: databases), firstName: firstPlayerName),
            systemFiles: ConsoleSystemFiles(keysFile: console(root: root).appendingPathComponent("prod.keys"), systemFolder: places.system),
            cheats: ConsoleCheats(files: shared),
            amiibo: ConsoleAmiibo(files: shared, cache: caches(root: root).appendingPathComponent("amiibo", isDirectory: true))
        )
    }

    /// Where build folders a host exported are put for this app: the Files app's Potoo folder on
    /// iPhone and iPad, beside the app's data on the Mac.
    public static func buildFolders(root: URL) -> URL {
        #if os(iOS)
        URL.documentsDirectory.appendingPathComponent("Builds", isDirectory: true)
        #else
        root.appendingPathComponent("Builds", isDirectory: true)
        #endif
    }

    /// Where mods lie, a folder per game: in the Files app's Potoo folder on iPhone and iPad, so
    /// a mod can be put there by hand, beside the app's data on the Mac.
    public static func mods(root: URL) -> URL {
        #if os(iOS)
        URL.documentsDirectory.appendingPathComponent("Mods", isDirectory: true)
        #else
        root.appendingPathComponent("Mods", isDirectory: true)
        #endif
    }

    /// Where save files brought from elsewhere wait to be taken in: the Files app's Potoo folder
    /// on iPhone and iPad, so a save can be put there by hand, beside the app's data on the Mac.
    public static func importFolder(root: URL) -> URL {
        #if os(iOS)
        URL.documentsDirectory.appendingPathComponent("Import", isDirectory: true)
        #else
        root.appendingPathComponent("Import", isDirectory: true)
        #endif
    }

    /// What the player brought from their own console and what was fetched for it, on this device.
    static func console(root: URL) -> URL {
        root.appendingPathComponent("Console", isDirectory: true)
    }

    /// On a Mac, games save their screenshots as files in the Pictures folder; an iPhone or iPad
    /// has no folder for them, and the engine adds them to Photos.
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

    public static var defaultRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Potoo", isDirectory: true)
    }

    static func database(_ name: String, in folder: URL) throws(Reason) -> DatabaseQueue {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try DatabaseQueue(path: folder.appendingPathComponent("\(name).sqlite").path)
        } catch {
            throw Reason(error)
        }
    }
}

/// The device's stacks: one player's part open at a time.
struct LiveStacks: PlayerStacks {
    let device: DeviceParts
    nonisolated let players: any Players
    nonisolated let photos: any PlayerPhotos
    nonisolated let games: any GamesStorage

    init(device: DeviceParts) {
        self.device = device
        players = device.players
        photos = device.system.photos
        games = LiveGamesStorage(storage: device.storage)
    }

    func open(_ player: Player) async throws(Reason) -> OpenedPlayer {
        try await opening(player)
    }

    @MainActor
    private func opening(_ player: Player) async throws(Reason) -> OpenedPlayer {
        let log = Log("startup")
        var step = ContinuousClock.now
        let done = { (name: String) in
            log.note("step=\(name) ms=\((ContinuousClock.now - step).milliseconds)")
            step = .now
        }
        let app = try OpenedApp.open(player, on: device)
        done("stores")
        await app.registerModuleSettings()
        await app.attachWorkshop()
        done("settings")
        await app.installer.start()
        let installer = app.installer
        let drives = Task {
            for await _ in DriveChanges.stream() { await installer.drivesChanged() }
        }
        done("installer")
        await app.sessions.settleUnfinished()
        done("sessions")
        let saves = app.saves
        let sending = Task { await saves.sendWaiting() }
        let following = [drives, sending, EngineSettings.follow(installer: app.installer, engines: device.engines, settings: app.settings)]
        let opened: Opened
        do {
            let place = PlayerPlace(root: device.root, player: player.id)
            opened = try await BurrowConnection.connecting(try await Burrow.open(BurrowPlace.configuration(place, storage: device.storage)), with: app.connect)
        } catch {
            log.problem("step=burrow reason=\(Reason(error).code) ms=\((ContinuousClock.now - step).milliseconds)")
            await app.close(following: following)
            throw Reason(error)
        }
        done("burrow")
        return OpenedPlayer(services: app.services(burrow: opened, players: device.players)) {
            await app.close(following: following)
        }
    }

    func forget(_ player: PlayerID) async throws(Reason) -> Bool {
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
