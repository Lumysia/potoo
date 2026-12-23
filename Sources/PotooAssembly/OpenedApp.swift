#if canImport(Darwin)
import BurrowCore
import Foundation
import PotooAppModel
import PotooBuildClient
import PotooBurrow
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

/// One player's part of the app: their stores, and the services that act for them. Opened for
/// the player who plays and closed whole before another one's opens.
public struct OpenedApp: Sendable {
    public let player: Player
    public let engine: NxnativeRuntime
    public let device: DeviceInfo
    public let library: Library
    public let installer: GameInstaller
    public let saves: SavesModule
    public let sessions: PlaySessionsModule
    public let settings: SettingsModule
    let parts: DeviceParts
    let buildClient: BuildClients
    #if os(macOS)
    let thisMac: LocalBuildHost
    #endif
    let rooms: RoomsModule
    let records: RecordsModule
    let connected = ConnectedBurrow()

    #if os(iOS)
    static let cableWants: (@Sendable () -> Void)? = {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(CableWantList.changed as CFString), nil, nil, true)
    }
    #else
    static let cableWants: (@Sendable () -> Void)? = nil
    #endif

    static func open(_ player: Player, on parts: DeviceParts) throws(Reason) -> OpenedApp {
        let place = PlayerPlace(root: parts.root, player: player.id)
        let engines = parts.engines
        let client = BuildClients(burrow: BurrowBuildClient(roots: BurrowPlace.fileRoots(storage: parts.storage)), folders: parts.folders)
        let library = try Library(device: parts.library, player: try Assembly.database("library", in: place.databases))
        let settings = try SettingsModule(database: try Assembly.database("settings", in: place.databases), deviceClass: parts.deviceClass)
        #if os(macOS)
        let thisMac = LocalBuildHost()
        let thisMacChunks: (any ThisMacChunks)? = thisMac
        #else
        let thisMacChunks: (any ThisMacChunks)? = nil
        #endif
        let installer = try GameInstaller(database: parts.installs, device: parts.device, library: library, client: client, engines: engines, storage: parts.storage, workshopKinds: parts.workshopKinds, workshop: parts.workshop, thisMacChunks: thisMacChunks, announceCableWants: Self.cableWants)
        let saves = try self.saves(of: player, on: parts, settings: settings)
        let server = EmbeddedRoomServer()
        let installed = parts.installed
        let records = RecordsModule(server: server, settings: settings, accounts: { [engine = parts.engine] title, person in
            let build = try? await installed.current(of: title)
            return await (build.flatMap { try? engines.runtime(for: $0) } ?? engine).onlineAccount(for: person)
        })
        let rooms = RoomsModule(server: server, records: records, sentInvites: place.folder.appendingPathComponent("sent-invites.json"))
        let sessions = try PlaySessionsModule(
            database: try Assembly.database("play", in: place.databases),
            device: parts.device,
            parts: PlaySessionsModule.Parts(library: library, installer: installer, saves: saves, settings: settings, overlays: [parts.workshop, parts.cheats, parts.amiibo], engines: engines, rooms: rooms, players: parts.players, player: player.id, pictures: parts.system.pictures, photos: parts.system.photos)
        )
        #if os(macOS)
        return OpenedApp(
            player: player, engine: parts.engine, device: parts.device, library: library, installer: installer, saves: saves, sessions: sessions,
            settings: settings, parts: parts, buildClient: client, thisMac: thisMac, rooms: rooms, records: records
        )
        #else
        return OpenedApp(
            player: player, engine: parts.engine, device: parts.device, library: library, installer: installer, saves: saves, sessions: sessions,
            settings: settings, parts: parts, buildClient: client, rooms: rooms, records: records
        )
        #endif
    }

    static func saves(of player: Player, on parts: DeviceParts, settings: SettingsModule) throws(Reason) -> SavesModule {
        try SavesModule(
            database: try Assembly.database("saves", in: PlayerPlace(root: parts.root, player: player.id).databases),
            store: parts.saves,
            player: player,
            device: parts.device.id,
            cloud: player.person.map { ICloudSaveCloud(container: parts.iCloudContainer, device: parts.device.id, person: $0) },
            people: { [players = parts.players] () async throws(Reason) in
                let online = try await players.all().compactMap { player in player.person.map { (player.slot, $0) } }
                return Dictionary(online) { first, _ in first }
            },
            engine: { [engine = parts.engine, engines = parts.engines, installed = parts.installed] title throws(Reason) in
                guard let build = try await installed.current(of: title) else { return SavesModule.GameEngine(runtime: engine, build: nil) }
                return SavesModule.GameEngine(runtime: try engines.runtime(for: build), build: build)
            },
            storage: parts.storage,
            settings: settings
        )
    }

    static func eraseSaves(of player: Player, on parts: DeviceParts) async throws(Reason) {
        let databases = PlayerPlace(root: parts.root, player: player.id).databases
        let settings = try SettingsModule(database: try Assembly.database("settings", in: databases), deviceClass: parts.deviceClass)
        try await saves(of: player, on: parts, settings: settings).eraseSaves(of: player.slot)
    }

    /// Registers the settings the running app offers: each module's own and every installed
    /// build's, for a tool that opens the stores without starting the app.
    public func registerSettings() async {
        await registerModuleSettings()
        await EngineSettings.register(installer: installer, engines: parts.engines, settings: settings)
    }

    /// Gives the device's workshop this player's library and what each installed game can do.
    func attachWorkshop() async {
        let installed = parts.installed, engines = parts.engines, device = parts.device
        await parts.workshop.use(library) { title in
            guard let build = try? await installed.current(of: title), let runtime = try? engines.runtime(for: build) else { return nil }
            return await runtime.capabilities(of: build, on: device)
        }
    }

    func registerModuleSettings() async {
        await settings.register(SavesModule.settings, from: "saves", for: nil)
        await settings.register([AccentTheme.definition], from: "appearance", for: nil)
        await settings.register(GameRecordSettings.definitions, from: "scores", for: nil)
    }

    func connect(_ burrow: Burrow) async throws(BurrowError) {
        let data = burrow.data
        try await data.register(DataKinds.all)
        await connected.hold(burrow)
        await burrow.files.keepAttachments(MediaLimits.kept)
        await library.connect(data)
        await installer.connect(data)
        await settings.connect(data)
        await saves.connect(data, as: burrow.identity.thisDevice.description)
        let me = PeerDevice(person: burrow.identity.me, device: burrow.identity.thisDevice)
        await sessions.connect(data, as: me, directory: burrow.friends.directory, events: burrow.events)
        await sessions.showRing { await MainActor.run { burrow.identity.devices.thisDevice?.color } }
        await records.connect(data, directory: burrow.friends.directory, as: burrow.identity.me)
        await rooms.connect(RoomsModule.Parts(live: burrow.live, conversations: burrow.conversations, data: data, directory: burrow.friends.directory, me: me, events: burrow.events))
        try? await OwnDevice.announce(device, to: burrow)
        await buildClient.burrow.connect(burrow)
        await parts.workshop.connect(burrow, incoming: AppFolder.temporary.rawValue, at: parts.storage.folder(.temporary))
        #if os(macOS)
        await thisMac.connect(burrow)
        #endif
    }

    /// Ends everything this player's part runs: rooms are left (a hosted one closes for its
    /// guests), the installer's work stops where it can resume, and Burrow closes.
    func close(following: [Task<Void, Never>]) async {
        for room in await rooms.joined() {
            await rooms.leave(room)
        }
        for task in following { task.cancel() }
        await installer.stop()
        await buildClient.burrow.disconnect()
        await rooms.disconnect()
        await records.disconnect()
        await sessions.disconnect()
        await saves.disconnect()
        await settings.disconnect()
        await library.disconnect()
        await parts.workshop.disconnect()
        #if os(macOS)
        await thisMac.disconnect()
        #endif
        await connected.close()
    }

    var thisMacHost: (any ThisMacHost)? {
        #if os(macOS)
        thisMac
        #else
        nil
        #endif
    }

    func services(burrow: Opened, players: any Players) -> AppServices {
        AppServices(
            library: library,
            installer: installer,
            buildClient: buildClient,
            sessions: sessions,
            saves: saves,
            rooms: rooms,
            records: records,
            workshop: parts.workshop,
            workshopKinds: parts.workshopKinds,
            settings: settings,
            system: parts.system,
            burrow: burrow,
            player: player,
            players: players,
            thisMac: thisMacHost,
            systemFiles: parts.systemFiles,
            cheats: parts.cheats,
            amiibo: parts.amiibo,
            importFolder: Assembly.importFolder(root: parts.root)
        )
    }
}

/// The Burrow a player's part connected, whenever that happened: at open, or later when the
/// player set up an identity. Closing the part closes it.
actor ConnectedBurrow {
    private var burrow: Burrow?

    func hold(_ burrow: Burrow) {
        self.burrow = burrow
    }

    func close() async {
        await burrow?.close()
        burrow = nil
    }
}
#endif
