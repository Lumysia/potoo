#if canImport(Darwin)
import Foundation
import GRDB
import PotooAppModel
import PotooICloud
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooNxnative
import PotooPlay
import PotooSaves
import PotooSettings
import PotooSystem

public struct OpenedApp: Sendable {
    public var services: AppServices
    public var engine: NxnativeRuntime
    public var device: DeviceInfo
    let installer: GameInstaller
    let sessions: PlaySessionsModule
    let engines: EngineRegistry
    let settings: SettingsModule

    /// Registers the settings the running app offers: each module's own and every installed
    /// build's, for a tool that opens the stores without starting the app.
    public func registerSettings() async {
        await registerModuleSettings()
        await EngineSettings.register(installer: installer, engines: engines, settings: settings)
    }

    func registerModuleSettings() async {
        await settings.register(SavesModule.settings, from: "saves", for: nil)
    }
}

public enum Assembly {
    public static let unavailable: Set<AppFeature> = [.online, .buildHosts, .rooms, .workshop]

    public static func live(root: URL, deviceClass: DeviceClass, iCloudContainer: String? = nil) async throws(Reason) -> AppServices {
        let app = try open(root: root, deviceClass: deviceClass, iCloudContainer: iCloudContainer)
        await app.registerModuleSettings()
        await app.installer.start()
        await app.sessions.settleUnfinished()
        _ = EngineSettings.follow(installer: app.installer, engines: app.engines, settings: app.settings)
        return app.services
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
        let rooms = UnbuiltRooms()
        let client = UnbuiltBuildClient()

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
            parts: PlaySessionsModule.Parts(library: library, installer: installer, saves: saves, settings: settings, overlays: workshop, engines: engines, rooms: nil)
        )
        let services = AppServices(
            library: library,
            installer: installer,
            buildClient: client,
            sessions: sessions,
            saves: saves,
            rooms: rooms,
            workshop: workshop,
            workshopKinds: workshopKinds,
            settings: settings,
            media: UnbuiltMedia(),
            system: system,
            burrow: nil,
            unavailable: unavailable
        )
        return OpenedApp(services: services, engine: engine, device: device, installer: installer, sessions: sessions, engines: engines, settings: settings)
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
