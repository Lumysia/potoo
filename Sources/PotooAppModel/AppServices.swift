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
    func offer(of choice: PlayChoice, title: TitleID) async -> HostGame? {
        await buildClient.catalog(of: choice.host)?.games.first { $0.title == title }
    }

    func friendRoomEntries(for title: TitleID) async -> [FriendRoomEntry] {
        guard let compatibility = try? await sessions.compatibility(of: title) else { return [] }
        var entries: [FriendRoomEntry] = []
        for room in await rooms.friendRooms() where room.pass.title == title || compatibility.meets(room.pass.compatibility) {
            var unavailable: Reason?
            if case .unavailable(let reason) = await rooms.availability(of: room.pass) { unavailable = reason }
            entries.append(FriendRoomEntry(room: room, isForAnotherGame: room.pass.title != title, mismatch: compatibility.difference(from: room.pass.compatibility), unavailable: unavailable))
        }
        return entries
    }

    /// The installed game that joins a room: the one asked for, the room's own, or another that
    /// plays with it, one that fits before one whose difference is then named. Nil when none is.
    func game(joining pass: RoomPass, preferring title: TitleID? = nil) async -> TitleID? {
        let installed = await installer.states().filter { $0.current != nil }.map(\.title)
        let first = [title, pass.title].compactMap(\.self).filter(installed.contains)
        var mismatched: TitleID?
        for candidate in first + installed.filter({ !first.contains($0) }) {
            guard let compatibility = try? await sessions.compatibility(of: candidate) else { continue }
            guard candidate == pass.title || compatibility.meets(pass.compatibility) else { continue }
            if compatibility.difference(from: pass.compatibility) == nil { return candidate }
            mismatched = mismatched ?? candidate
        }
        return mismatched
    }
}

public struct FriendRoomEntry: Hashable, Sendable {
    public var room: PotooInterface.FriendRoom
    public var isForAnotherGame: Bool
    public var mismatch: RoomCompatibility.Part?
    public var unavailable: Reason?
    public var isJoinable: Bool { mismatch == nil && unavailable == nil && room.players < room.capacity }
}
