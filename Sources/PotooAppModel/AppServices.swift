import BurrowCore
import Foundation
import PotooInterface

public struct AppServices: Sendable {
    public var library: any GameLibrary
    public var installer: any Installer
    public var buildClient: any BuildServiceClient
    public var covers: GameCovers
    public var sessions: any PlaySessions
    public var saves: any Saves
    public var rooms: any Rooms
    public var records: any GameRecords
    public var workshop: any Workshop
    public var workshopKinds: Registry<WorkshopKind>
    public var settings: any SettingsStore
    public var system: SystemServices
    public var burrow: Opened
    public var player: Player
    public var players: any Players
    public var thisMac: (any ThisMacHost)?
    public var systemFiles: (any SystemFiles)?
    public var gameSigning: (any GameSigning)?
    public var cheats: (any CheatLibrary)?
    public var amiibo: (any AmiiboLibrary)?
    public var importFolder: URL

    public init(
        library: any GameLibrary,
        installer: any Installer,
        buildClient: any BuildServiceClient,
        sessions: any PlaySessions,
        saves: any Saves,
        rooms: any Rooms,
        records: any GameRecords,
        workshop: any Workshop,
        workshopKinds: Registry<WorkshopKind>,
        settings: any SettingsStore,
        system: SystemServices,
        burrow: Opened,
        player: Player,
        players: any Players,
        thisMac: (any ThisMacHost)? = nil,
        systemFiles: (any SystemFiles)? = nil,
        gameSigning: (any GameSigning)? = nil,
        cheats: (any CheatLibrary)? = nil,
        amiibo: (any AmiiboLibrary)? = nil,
        importFolder: URL? = nil
    ) {
        self.library = library
        self.installer = installer
        self.buildClient = buildClient
        covers = GameCovers(client: buildClient, folder: system.storage.folder(.covers))
        self.sessions = sessions
        self.saves = saves
        self.rooms = rooms
        self.records = records
        self.workshop = workshop
        self.workshopKinds = workshopKinds
        self.settings = settings
        self.system = system
        self.burrow = burrow
        self.player = player
        self.players = players
        self.thisMac = thisMac
        self.systemFiles = systemFiles
        self.gameSigning = gameSigning
        self.cheats = cheats
        self.amiibo = amiibo
        self.importFolder = importFolder ?? system.storage.folder(.temporary).appendingPathComponent("Import", isDirectory: true)
    }
}

extension AppServices {
    public func roomCompatibility(of title: TitleID) async throws(Reason) -> RoomCompatibility {
        guard let build = await installer.state(of: title).current else { throw .notInstalled }
        let mods = await library.choice(for: title)?.mods ?? []
        return build.compatibility(gameplayMods: try mods.gameplayDigest())
    }

    func offer(of choice: PlayChoice, title: TitleID) async -> HostGame? {
        await buildClient.catalog(of: choice.host)?.games.first { $0.title == title }
    }

    func friendRoomEntries(for title: TitleID) async -> [FriendRoomEntry] {
        guard let compatibility = try? await roomCompatibility(of: title) else { return [] }
        var entries: [FriendRoomEntry] = []
        for room in await rooms.friendRooms(title: title) {
            var unavailable: Reason?
            if case .unavailable(let reason) = await rooms.availability(of: room.pass) { unavailable = reason }
            entries.append(FriendRoomEntry(room: room, mismatch: compatibility.difference(from: room.pass.compatibility), unavailable: unavailable))
        }
        return entries
    }
}

public struct FriendRoomEntry: Hashable, Sendable {
    public var room: PotooInterface.FriendRoom
    public var mismatch: RoomCompatibility.Part?
    public var unavailable: Reason?
    public var isJoinable: Bool { mismatch == nil && unavailable == nil && room.players < room.capacity }
}
