#if canImport(Darwin)
import BurrowAssembly
import BurrowCore
import Foundation
import GRDB
import PotooBuildClient
import PotooBurrow
import PotooAppModel
import PotooBuildFolder
import PotooICloud
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooNxnative
import PotooPlay
import PotooRoomServer
import PotooRooms
import PotooSaves
import PotooSettings
import PotooSystem

public struct OpenedApp: Sendable {
    public let engine: NxnativeRuntime
    public let device: DeviceInfo
    public let library: Library
    public let installer: GameInstaller
    public let saves: SavesModule
    public let sessions: PlaySessionsModule
    public let settings: SettingsModule
    let engines: EngineRegistry
    let storage: LiveStorage
    let system: SystemServices
    let buildClient: BuildClients
    #if os(macOS)
    let thisMac = LocalBuildHost()
    #endif
    let rooms: RoomsModule
    let workshop: any Workshop
    let workshopKinds: Registry<WorkshopKind>

    /// Registers the settings the running app offers: each module's own and every installed
    /// build's, for a tool that opens the stores without starting the app.
    public func registerSettings() async {
        await registerModuleSettings()
        await EngineSettings.register(installer: installer, engines: engines, settings: settings)
    }

    func registerModuleSettings() async {
        await settings.register(SavesModule.settings, from: "saves", for: nil)
    }

    func connect(_ burrow: Burrow) async throws(BurrowError) {
        let data = burrow.data
        try await data.register(DataKinds.all)
        await library.connect(data)
        await installer.connect(data)
        await settings.attach(data)
        await saves.connect(data)
        let me = PeerDevice(person: burrow.identity.me, device: burrow.identity.thisDevice)
        await sessions.attach(data, as: me)
        await rooms.connect(RoomsModule.Parts(live: burrow.live, conversations: burrow.conversations, data: data, directory: burrow.friends.directory, me: me))
        await buildClient.burrow.connect(burrow)
        #if os(macOS)
        await thisMac.connect(burrow)
        #endif
    }

    var thisMacHost: (any ThisMacHost)? {
        #if os(macOS)
        thisMac
        #else
        nil
        #endif
    }

    func services(burrow: Opened) -> AppServices {
        AppServices(
            library: library,
            installer: installer,
            buildClient: buildClient,
            sessions: sessions,
            saves: saves,
            rooms: rooms,
            workshop: workshop,
            workshopKinds: workshopKinds,
            settings: settings,
            media: UnbuiltMedia(),
            system: system,
            burrow: burrow,
            unavailable: Assembly.unavailable,
            thisMac: thisMacHost
        )
    }
}

public enum Assembly {
    public static let unavailable: Set<AppFeature> = [.workshop]

    public static func live(root: URL, deviceClass: DeviceClass, iCloudContainer: String? = nil) async throws(Reason) -> AppServices {
        let app = try open(root: root, deviceClass: deviceClass, iCloudContainer: iCloudContainer)
        await app.registerModuleSettings()
        await app.installer.start()
        await app.sessions.settleUnfinished()
        _ = EngineSettings.follow(installer: app.installer, engines: app.engines, settings: app.settings)
        do {
            let opened = try await Burrow.open(BurrowPlace.configuration(root: root, storage: app.storage))
            return app.services(burrow: try await BurrowConnection.connecting(opened, with: app.connect))
        } catch {
            throw Reason(error)
        }
    }

    public static func open(root: URL, deviceClass: DeviceClass, iCloudContainer: String? = nil) throws(Reason) -> OpenedApp {
        let storage = try LiveStorage(root: root)
        let device = try LiveDeviceStatus.info(deviceClass: deviceClass, idFile: root.appendingPathComponent("device-id"))
        let system = SystemServices(storage: storage, notifier: LiveNotifier(), device: LiveDeviceStatus(device: device), controllers: LiveControllers())
        let databases = root.appendingPathComponent("Databases", isDirectory: true)
        let engine = NxnativeRuntime(places: NxnativePlaces(root: root.appendingPathComponent("Engine", isDirectory: true), caches: root.appendingPathComponent("Caches", isDirectory: true)))
        let engines = try EngineRegistry([EngineDescriptor(id: engine.engine, name: "nxnative", runtime: engine)])
        let workshopKinds = try Registry(WorkshopKind.standard)
        let workshop = UnbuiltWorkshop()
        let rooms = RoomsModule(server: EmbeddedRoomServer())
        let burrowClient = BurrowBuildClient(roots: BurrowPlace.fileRoots(storage: storage))
        let client = BuildClients(burrow: burrowClient, folders: try FolderBuildClient(folder: buildFolders(root: root), state: root.appendingPathComponent("build-folder-requests.json")))

        let library = try Library(database: try database("library", in: databases))
        let settings = try SettingsModule(database: try database("settings", in: databases), deviceClass: deviceClass)
        let installer = try GameInstaller(database: try database("install", in: databases), device: device, library: library, client: client, engines: engines, storage: storage, workshopKinds: workshopKinds, workshop: workshop)
        let saves = try SavesModule(
            database: try database("saves", in: databases),
            device: device.id,
            cloud: ICloudSaveCloud(container: iCloudContainer, device: device.id),
            runtime: { title throws(Reason) in
                guard let build = await installer.state(of: title).current else { throw .notInstalled }
                return try engines.runtime(for: build)
            },
            storage: storage,
            settings: settings
        )
        let sessions = try PlaySessionsModule(
            database: try database("play", in: databases),
            device: device,
            parts: PlaySessionsModule.Parts(library: library, installer: installer, saves: saves, settings: settings, overlays: workshop, engines: engines, rooms: rooms)
        )
        return OpenedApp(
            engine: engine, device: device, library: library, installer: installer, saves: saves, sessions: sessions, settings: settings,
            engines: engines, storage: storage, system: system, buildClient: client, rooms: rooms, workshop: workshop, workshopKinds: workshopKinds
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

    public static var defaultRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Potoo", isDirectory: true)
    }

    private static func database(_ name: String, in folder: URL) throws(Reason) -> DatabaseQueue {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try DatabaseQueue(path: folder.appendingPathComponent("\(name).sqlite").path)
        } catch {
            throw Reason(error)
        }
    }
}
#endif
