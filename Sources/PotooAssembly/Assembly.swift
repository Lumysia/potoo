#if canImport(Darwin)
import BurrowAssembly
import BurrowCore
import Foundation
import GRDB
import PotooAppModel
import PotooBuildFolder
import PotooConsole
import PotooGameApps
import PotooICloud
import PotooInstall
import PotooInterface
import PotooLibrary
#if os(macOS)
import PotooMacHost
import PotooMacNative
import PotooS2Arm
#endif
import PotooNxnative
import PotooPlayers
import PotooPPSSPP
import PotooPSP
import PotooSaveSync
import PotooSigning
import PotooSystem
import PotooWorkshop

struct DeviceParts: Sendable {
    let root: URL
    let deviceClass: DeviceClass
    let iCloudContainer: String?
    let hasICloud: Bool
    let platforms: GamePlatforms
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
    let signer: DeviceSigner
    let cheats: PlatformCheats
    let amiibo: ConsoleAmiibo

    var installed: InstalledBuilds {
        InstalledBuilds(database: installs, storage: storage, device: device)
    }
}

public enum Assembly {
    public static func live(root: URL, deviceClass: DeviceClass, iCloudContainer: String? = nil, firstPlayerName: String, pictures: any PlayerPictures) throws(Reason) -> any PlayerStacks {
        let cleared = data(root: root).startAfresh()
        let log = LiveLog(folder: caches(root: root).appendingPathComponent("logs", isDirectory: true), subsystem: Bundle.main.bundleIdentifier ?? "potoo")
        Log.send(to: log)
        BurrowLog.send(to: BurrowLines(log: log))
        if !cleared.isEmpty { Log("startup").note("keychain items of an earlier install cleared: \(cleared.count)") }
        #if os(macOS)
        Task { await LocalBuildHost(of: .potoo).registerUpdatedProgram() }
        #endif
        return LiveStacks(device: try device(root: root, deviceClass: deviceClass, iCloudContainer: iCloudContainer, firstPlayerName: firstPlayerName, pictures: pictures))
    }

    nonisolated static func data(root: URL) -> LiveDeviceData {
        #if os(macOS)
        let library: URL? = URL.libraryDirectory
        #else
        let library: URL? = nil
        #endif
        return LiveDeviceData(root: root, library: library, keychain: KeychainLeftovers(items: SystemKeychainItems(), bundle: Bundle.main.bundleIdentifier ?? AppBundle.identifier))
    }

    public static func open(root: URL, deviceClass: DeviceClass, firstPlayerName: String) async throws(Reason) -> OpenedApp {
        let device = try device(root: root, deviceClass: deviceClass, iCloudContainer: nil, firstPlayerName: firstPlayerName, pictures: NoPlayerPictures())
        return try OpenedApp.open(try await device.players.active(), on: device, running: try await RunningDevice(device))
    }

    static func device(root: URL, deviceClass: DeviceClass, iCloudContainer: String?, firstPlayerName: String, pictures: any PlayerPictures) throws(Reason) -> DeviceParts {
        NxnativeRuntime.prepareProcess()
        let storage = try LiveStorage(root: root)
        let device = try LiveDeviceStatus.info(deviceClass: deviceClass, idFile: root.appendingPathComponent("device-id"))
        let system = SystemServices(storage: storage, notifier: LiveNotifier(), device: LiveDeviceStatus(device: device), controllers: LiveControllers(), pictures: pictures, photos: LivePlayerPhotos(storage: storage), owner: LiveOwnerCheck())
        let databases = root.appendingPathComponent("Databases", isDirectory: true)
        try LibraryMerge.run(device: databases.appendingPathComponent("library.sqlite"), players: PlayerPlace.libraries(in: root))
        let places = NxnativePlaces(root: root.appendingPathComponent("Engine", isDirectory: true), caches: caches(root: root), screenshots: screenshots)
        let signer = signer(root: root)
        #if os(macOS)
        let keeper = KeeperProgram(Bundle.main.bundleURL.appending(path: "Contents/MacOS/potoo-session"), places: places)
        let engine = NxnativeRuntime(places: places, signer: signer, keeper: keeper)
        let engines = [nxnative(engine)] + apps(beside: engine, places: places, keeper: keeper)
        #else
        let history = HistoryWriter(ICloudFiles())
        let engine = NxnativeRuntime(places: places, signer: signer, history: history)
        let engines = [nxnative(engine), ppsspp(beside: engine, places: places, signer: signer, history: history)]
        #endif
        let workshopKinds = try Registry(WorkshopKind.standard)
        let shared = ICloudSharedFiles(container: iCloudContainer, local: console(root: root))
        return DeviceParts(
            root: root,
            deviceClass: deviceClass,
            iCloudContainer: iCloudContainer,
            hasICloud: AppSignature.running.hasICloud,
            platforms: try GamePlatforms([.nintendoSwitch, .psp]),
            engine: engine,
            engines: try EngineRegistry(engines),
            device: device,
            storage: storage,
            system: system,
            folders: try FolderBuildClient(folder: buildFolders(root: root), state: root.appendingPathComponent("build-folder-requests.json")),
            library: try database("library", in: databases),
            installs: try database("install", in: databases),
            saves: try database("saves", in: databases),
            workshop: WorkshopModule(folder: mods(root: root), scratch: caches(root: root).appendingPathComponent("mods", isDirectory: true), layouts: ByPlatform([(.nintendoSwitch, ConsoleMods()), (.psp, PSPMods())]), kinds: workshopKinds, platform: deviceClass.platform),
            workshopKinds: workshopKinds,
            players: try PlayersModule(database: try database("players", in: databases), firstName: firstPlayerName),
            systemFiles: ConsoleSystemFiles(keysFile: LocalHostSettings.consoleKeys(in: root), systemFolder: places.system),
            signer: signer,
            cheats: PlatformCheats(ByPlatform([(.nintendoSwitch, ConsoleCheats(files: shared)), (.psp, PSPCheats(files: shared))])),
            amiibo: ConsoleAmiibo(files: shared, cache: caches(root: root).appendingPathComponent("amiibo", isDirectory: true))
        )
    }

    /// It comes first, as the one a game with no build yet is asked about.
    private static func nxnative(_ runtime: NxnativeRuntime) -> EngineDescriptor {
        EngineDescriptor(id: runtime.engine, name: "nxnative", runtime: runtime, savesOf: [GamePlatform.nintendoSwitch.id])
    }

    #if os(macOS)
    private static func apps(beside nxnative: NxnativeRuntime, places: NxnativePlaces, keeper: KeeperProgram) -> [EngineDescriptor] {
        let apps: [(engine: any GameAppEngine, name: String, savesOf: Set<GamePlatformID>)] = [
            (MacNativeEngine(screenshots: places.screenshots), "MacNativeGames", []),
            (S2ArmEngine(), "S2Arm", []),
            (PSPEngine(), "PPSSPP", [GamePlatform.psp.id]),
        ]
        return apps.map { EngineDescriptor(id: $0.engine.id, name: $0.name, runtime: GameAppRuntime($0.engine, places: places, saves: nxnative, keeper: keeper, launcher: ChildGames()), mods: $0.engine.capabilities, savesOf: $0.savesOf) }
    }
    #else
    private static func ppsspp(beside nxnative: NxnativeRuntime, places: NxnativePlaces, signer: DeviceSigner, history: any SaveHistoryWriter) -> EngineDescriptor {
        let rooms = PSPRooms(), engine = PSPEngine(rooms: rooms), launcher = PSPGames(rooms)
        let keeper = KeptHere(SessionKeeping(GameKeeper(engine, places: places, saves: nxnative), saves: nxnative, history: history, launcher: launcher))
        let runtime = GameAppRuntime(engine, places: places, saves: nxnative, keeper: keeper, launcher: launcher, signer: signer)
        return EngineDescriptor(id: engine.id, name: "PPSSPP", runtime: runtime, mods: engine.capabilities, savesOf: [GamePlatform.psp.id])
    }
    #endif

    private static func signer(root: URL) -> DeviceSigner {
        #if os(iOS) && !targetEnvironment(simulator)
        let isRequired = true
        #else
        let isRequired = false
        #endif
        let signer = DeviceSigner(isRequired: isRequired, app: .running, vault: KeychainVault(service: KeychainLeftovers.signing))
        do throws(Reason) {
            if try signer.takeDelivered(from: root.appendingPathComponent("Signing", isDirectory: true)) {
                Log("signing").note("certificate=imported")
            }
        } catch {
            Log("signing").problem("certificate=refused reason=\(error.logged)")
        }
        return signer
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
        let following = [sending, EngineSettings.follow(installer: app.installer, engines: device.engines, settings: app.settings)]
        let opened: Opened
        do {
            let ready: Opened
            if let kept {
                ready = .ready(kept)
            } else {
                ready = try await Burrow.open(BurrowPlace.configuration(PlayerPlace(root: device.root, player: player.id), storage: device.storage))
            }
            opened = try await BurrowConnection.connecting(ready, with: app.connect)
        } catch {
            log.problem("step=burrow reason=\(Reason(error).code) ms=\((ContinuousClock.now - step).milliseconds)")
            await app.close(following: following, keepingDownloads: true)
            throw Reason(error)
        }
        done("burrow")
        return OpenedPlayer(services: app.services(burrow: opened, players: device.players)) { keepingDownloads in
            await app.close(following: following, keepingDownloads: keepingDownloads)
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
