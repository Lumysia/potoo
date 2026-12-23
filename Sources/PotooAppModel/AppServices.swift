import Foundation
import PotooInterface
import enum BurrowCore.Opened

public enum AppFeature: Hashable, Sendable, CaseIterable {
    case buildHosts
    case rooms
}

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
    /// Who plays now; the services above are theirs.
    public var player: Player
    public var players: any Players
    public var unavailable: Set<AppFeature>
    /// This Mac as a build host; nil where the app can't run one.
    public var thisMac: (any ThisMacHost)?
    /// The player's own console files; nil where no engine reads any.
    public var systemFiles: (any SystemFiles)?
    /// Cheats for the engine's games; nil where no engine takes any.
    public var cheats: (any CheatLibrary)?
    /// The player's amiibo; nil where no engine reads any.
    public var amiibo: (any AmiiboLibrary)?
    /// Where save files brought from elsewhere wait to be taken in: the Files app's Potoo folder
    /// on iPhone and iPad.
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
        unavailable: Set<AppFeature> = [],
        thisMac: (any ThisMacHost)? = nil,
        systemFiles: (any SystemFiles)? = nil,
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
        self.unavailable = unavailable
        self.thisMac = thisMac
        self.systemFiles = systemFiles
        self.cheats = cheats
        self.amiibo = amiibo
        self.importFolder = importFolder ?? system.storage.folder(.temporary).appendingPathComponent("Import", isDirectory: true)
    }

    public func isAvailable(_ feature: AppFeature) -> Bool {
        !unavailable.contains(feature)
    }
}

extension AppServices {
    /// What decides whether this device's installed build can play in a room for the game with others.
    public func roomCompatibility(of title: TitleID) async throws(Reason) -> RoomCompatibility {
        guard let build = await installer.state(of: title).current else { throw .notInstalled }
        let mods = await library.choice(for: title)?.mods ?? []
        return build.compatibility(gameplayMods: try mods.gameplayDigest())
    }

    /// The game as the host the library chose it from lists it, while that host's catalog is known.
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

/// A friend's room for this game and what keeps this device out of it, if anything.
public struct FriendRoomEntry: Hashable, Sendable {
    public var room: FriendRoom
    public var mismatch: RoomCompatibility.Part?
    public var unavailable: Reason?
    public var isJoinable: Bool { mismatch == nil && unavailable == nil && room.players < room.capacity }
}
