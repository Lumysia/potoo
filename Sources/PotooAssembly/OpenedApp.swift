#if canImport(Darwin)
import BurrowCore
import Foundation
import PotooAppModel
import PotooBell
import PotooBurrow
import PotooICloud
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooPlay
import PotooRooms
import PotooSaveSync
import PotooSaves
import PotooSettings
import PotooSystem
import PotooVoice

public struct OpenedApp: Sendable {
    public let player: Player
    public let device: DeviceInfo
    public let library: Library
    public let installer: GameInstaller
    public let saves: SavesModule
    public let sessions: PlaySessionsModule
    public let settings: SettingsModule
    let parts: DeviceParts
    let running: RunningDevice
    let rooms: RoomsModule
    let records: RecordsModule
    let voice: LiveVoice
    let sharing: LiveSharing
    let ownDevice = OwnDevice()

    public var engines: EngineRegistry { parts.engines }

    static func open(_ player: Player, on parts: DeviceParts, running: RunningDevice) throws(Reason) -> OpenedApp {
        let place = PlayerPlace(root: parts.root, player: player.id)
        let engines = parts.engines
        let installer = running.downloads.installer
        let library = try Library(games: running.games, player: try Assembly.database("library", in: place.databases))
        let settings = try SettingsModule(database: try Assembly.database("settings", in: place.databases), deviceClass: parts.deviceClass)
        let saves = try self.saves(of: player, on: parts, settings: settings)
        let server = RoomServices(parts.linked.roomServers)
        let installed = parts.installed
        let records = RecordsModule(server: server, settings: settings, accounts: { [platforms = parts.platforms] title, person in
            let build = try? await installed.current(of: title)
            let runtime = build.flatMap { try? engines.runtime(for: $0) } ?? (try? engines.runtime(forSavesOf: title, among: platforms))
            return await runtime?.onlineAccount(for: person)
        })
        let rooms = RoomsModule(server: server, records: records, sentInvites: place.folder.appendingPathComponent("sent-invites.json"))
        let sessions = try PlaySessionsModule(
            database: try Assembly.database("play", in: place.databases),
            device: parts.device,
            parts: PlaySessionsModule.Parts(library: library, installer: installer, saves: saves, settings: settings, overlays: parts.overlays, engines: engines, rooms: rooms, players: parts.players, player: player.id, pictures: parts.system.pictures, photos: parts.system.photos)
        )
        let voice = LiveVoice(isSwitchedBySystem: parts.system.calls != nil) { [sessions] in await sessions.leaveSound(toCall: $0) }
        let sharing = LiveSharing(voice: voice, sessions: sessions) { [library] title in await library.item(title)?.entry.name.resolved() ?? title.rawValue }
        return OpenedApp(
            player: player, device: parts.device, library: library, installer: installer, saves: saves, sessions: sessions,
            settings: settings, parts: parts, running: running, rooms: rooms, records: records, voice: voice, sharing: sharing
        )
    }

    static func saves(of player: Player, on parts: DeviceParts, settings: SettingsModule) throws(Reason) -> SavesModule {
        try SavesModule(
            database: try Assembly.database("saves", in: PlayerPlace(root: parts.root, player: player.id).databases),
            store: parts.saves,
            player: player,
            device: parts.device.id,
            places: player.person.map { places(of: $0, on: parts) },
            people: { [players = parts.players] () async throws(Reason) in
                let online = try await players.all().compactMap { player in player.person.map { (player.slot, $0) } }
                return Dictionary(online) { first, _ in first }
            },
            engine: { [platforms = parts.platforms, engines = parts.engines, installed = parts.installed] title throws(Reason) in
                guard let build = try await installed.current(of: title) else {
                    return SavesModule.GameEngine(runtime: try engines.runtime(forSavesOf: title, among: platforms), build: nil)
                }
                return SavesModule.GameEngine(runtime: try engines.runtime(for: build), build: build)
            },
            platforms: parts.platforms,
            keepers: parts.engines.saveKeepers(among: parts.platforms),
            storage: parts.storage,
            settings: settings
        )
    }

    private static func places(of person: PersonRef, on parts: DeviceParts) -> SavePlaces {
        let iCloud = parts.hasICloud ? SyncedSaves(over: ICloudChannel(container: parts.iCloudContainer), of: person) : nil
        return SavePlaces(iCloud: iCloud, folders: SaveFolderPicker(of: person, on: parts))
    }

    static func eraseSaves(of player: Player, on parts: DeviceParts) async throws(Reason) {
        let databases = PlayerPlace(root: parts.root, player: player.id).databases
        let settings = try SettingsModule(database: try Assembly.database("settings", in: databases), deviceClass: parts.deviceClass)
        try await saves(of: player, on: parts, settings: settings).eraseSaves(of: player.slot)
    }

    public func registerSettings() async {
        await registerModuleSettings()
        await EngineSettings.register(installer: installer, engines: parts.engines, settings: settings)
    }

    func registerModuleSettings() async {
        await settings.register(SavesModule.settings, from: "saves", for: nil)
        await settings.register([AccentTheme.definition], from: "appearance", for: nil)
        await settings.register(NoticeKind.definitions + [BellWays.definition, OwnRinging.definition], from: "notifications", for: nil)
        await settings.register(GameRecordSettings.definitions, from: "scores", for: nil)
    }

    func connect(_ burrow: Burrow) async throws(BurrowError) {
        LocalNetwork.noteUse()
        let data = burrow.data
        try await data.register(DataKinds.all)
        await running.downloads.connect(burrow, of: player.id)
        await burrow.files.keepAttachments(MediaLimits.kept)
        await library.connect(data)
        await settings.connect(data)
        await saves.connect(data, as: burrow.identity.thisDevice.description) { peer in
            await MainActor.run { burrow.identity.devices.all.contains { $0.id.description == peer } }
        }
        let me = PeerDevice(person: burrow.identity.me, device: burrow.identity.thisDevice)
        await sessions.connect(data, as: me, directory: burrow.friends.directory, events: burrow.events)
        await sessions.showRing { await MainActor.run { burrow.identity.devices.thisDevice?.color } }
        await records.connect(data, directory: burrow.friends.directory, as: burrow.identity.me)
        await rooms.connect(RoomsModule.Parts(live: burrow.live, conversations: burrow.conversations, data: data, directory: burrow.friends.directory, me: me, events: burrow.events))
        await voice.connect(burrow.calls, rooms: { [rooms] room async throws(Reason) in try await rooms.voiceLine(in: room) }, as: burrow.identity.me)
        await ownDevice.connect(device, to: burrow)
        await parts.workshop.connect(burrow, incoming: AppFolder.temporary.rawValue, at: parts.storage.folder(.temporary))
        #if os(macOS)
        await running.thisMac.connect(burrow)
        #endif
    }

    func close(following: [Task<Void, Never>], keepingDownloads: Bool) async {
        for room in await rooms.joined() {
            await rooms.leave(room)
        }
        for task in following { task.cancel() }
        await voice.disconnect()
        await rooms.disconnect()
        await records.disconnect()
        await ownDevice.disconnect()
        await sessions.disconnect()
        await saves.disconnect()
        await settings.disconnect()
        await library.disconnect()
        await parts.workshop.disconnect()
        #if os(macOS)
        await running.thisMac.disconnect()
        #endif
        await running.downloads.leave(player.id, keepingDownloads: keepingDownloads)
    }

    var thisMacHost: (any ThisMacHost)? {
        #if os(macOS)
        running.thisMac
        #else
        nil
        #endif
    }

    func services(burrow: Opened, players: any Players) -> AppServices {
        AppServices(
            platforms: parts.platforms,
            library: library,
            installer: installer,
            engines: parts.engines,
            buildClient: running.downloads.clients,
            sessions: sessions,
            saves: saves,
            saveSync: player.person == nil ? nil : saves,
            rooms: rooms,
            records: records,
            workshop: parts.workshop,
            workshopKinds: parts.workshopKinds,
            settings: settings,
            system: parts.system,
            burrow: burrow,
            player: player.id,
            slot: player.slot,
            players: players,
            usesBuildHosts: parts.linked.usesBuildHosts,
            gameFiles: parts.picked,
            bell: parts.bell,
            bellRelay: BellRelay.ofThisCopy,
            reportAddress: (Bundle.main.object(forInfoDictionaryKey: "PotooReportAddress") as? String).flatMap { $0.isEmpty ? nil : $0 },
            voice: voice,
            sharing: sharing,
            soundTesting: voice,
            thisMac: thisMacHost,
            systemFiles: parts.linked.systemFiles,
            gameSigning: parts.linked.gameSigning,
            cheats: parts.linked.cheats,
            amiibo: parts.linked.amiibo,
            importFolder: Assembly.importFolder(root: parts.root)
        )
    }
}
#endif
