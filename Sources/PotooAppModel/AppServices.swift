import BurrowCore
import Foundation
import PotooBell
import PotooBurrow
import PotooInterface

public struct AppServices: Sendable {
    public var platforms: GamePlatforms
    public var library: any GameLibrary
    public var installer: any Installer
    public var engines: EngineRegistry
    public var buildClient: any BuildServiceClient
    public var covers: GameCovers
    public var sessions: any PlaySessions
    public var saves: any Saves
    /// Nil for a player without an online identity, whose saves stay on this device.
    public var saveSync: (any SaveSync)?
    public var rooms: any Rooms
    public var records: any GameRecords
    public var workshop: any Workshop
    public var workshopKinds: Registry<WorkshopKind>
    public var settings: any SettingsStore
    public var system: SystemServices
    public var burrow: Opened
    public var player: PlayerID
    public var slot: UserSlot
    public var players: any Players
    /// Whether an engine here gets its games from a build host.
    public var usesBuildHosts: Bool
    /// Nil where no engine takes games from files on this device.
    public var gameFiles: (any GameFiles)?
    /// What this copy shares with its notification extension, nil where it has none.
    public var bell: BellPlace?
    public var bellRelay: BellRelay?
    /// Where reports about people go by mail, nil in a copy that names no address.
    public var reportAddress: String?
    /// Nil where this copy can't take part in calls.
    public var voice: (any Voice)?
    public var sharing: (any GameSharing)?
    /// Nil where the sound of calls can't be tested.
    public var soundTesting: (any SoundTesting)?
    public var thisMac: (any ThisMacHost)?
    public var systemFiles: (any SystemFiles)?
    public var gameSigning: (any GameSigning)?
    public var cheats: (any CheatLibrary)?
    public var amiibo: (any AmiiboLibrary)?
    public var importFolder: URL

    public init(
        platforms: GamePlatforms,
        library: any GameLibrary,
        installer: any Installer,
        engines: EngineRegistry,
        buildClient: any BuildServiceClient,
        sessions: any PlaySessions,
        saves: any Saves,
        saveSync: (any SaveSync)?,
        rooms: any Rooms,
        records: any GameRecords,
        workshop: any Workshop,
        workshopKinds: Registry<WorkshopKind>,
        settings: any SettingsStore,
        system: SystemServices,
        burrow: Opened,
        player: PlayerID,
        slot: UserSlot,
        players: any Players,
        usesBuildHosts: Bool,
        gameFiles: (any GameFiles)? = nil,
        bell: BellPlace? = nil,
        bellRelay: BellRelay? = nil,
        reportAddress: String? = nil,
        voice: (any Voice)? = nil,
        sharing: (any GameSharing)? = nil,
        soundTesting: (any SoundTesting)? = nil,
        thisMac: (any ThisMacHost)? = nil,
        systemFiles: (any SystemFiles)? = nil,
        gameSigning: (any GameSigning)? = nil,
        cheats: (any CheatLibrary)? = nil,
        amiibo: (any AmiiboLibrary)? = nil,
        importFolder: URL? = nil
    ) {
        self.platforms = platforms
        self.library = library
        self.installer = installer
        self.engines = engines
        self.buildClient = buildClient
        covers = GameCovers(client: buildClient, folder: system.storage.folder(.covers)) { (title, file) async throws(Reason) -> Bool in
            try await platforms.platform(of: title)?.art(.banner, of: title, to: file) ?? false
        }
        self.sessions = sessions
        self.saves = saves
        self.saveSync = saveSync
        self.rooms = rooms
        self.records = records
        self.workshop = workshop
        self.workshopKinds = workshopKinds
        self.settings = settings
        self.system = system
        self.burrow = burrow
        self.player = player
        self.slot = slot
        self.players = players
        self.usesBuildHosts = usesBuildHosts
        self.gameFiles = gameFiles
        self.bell = bell
        self.bellRelay = bellRelay
        self.reportAddress = reportAddress
        self.voice = voice
        self.sharing = sharing
        self.soundTesting = soundTesting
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

    func engineChoices(in catalog: HostCatalog) -> EngineChoices {
        catalog.engineChoices(on: system.device.device, with: engines)
    }

    func capabilities(of title: TitleID) async -> Set<Capability>? {
        guard let build = await installer.state(of: title).current, let runtime = try? engines.runtime(for: build) else { return nil }
        return await runtime.capabilities(of: build, on: system.device.device)
    }

    func offers(of wanted: (TitleID) -> Bool) async -> [GameOffer] {
        var found: [TitleID: [GameSource]] = [:]
        for host in await buildClient.hosts() {
            guard let catalog = await buildClient.catalog(of: host.id) else { continue }
            for game in catalog.games where wanted(game.title) {
                found[game.title, default: []].append(GameSource(host: host, game: game, engines: engineChoices(in: catalog)))
            }
        }
        var offers: [GameOffer] = []
        for sources in found.values.map(\.newestFirst) {
            offers.append(GameOffer(sources: sources, cover: await covers.cover(of: sources[0].game, from: sources[0].host.id)))
        }
        return offers.sorted { $0.game.name.resolved().localizedStandardCompare($1.game.name.resolved()) == .orderedAscending }
    }

    func get(_ plan: InstallPlan) async throws(Reason) {
        try await library.add(plan.game, from: plan.host)
        try await library.choose(plan.choice())
        try await installer.prepare(plan.game.title, on: nil)
    }

    func add(_ files: [URL], through gameFiles: any GameFiles) async throws(Reason) {
        let host = try await gameFiles.add(files)
        guard let catalog = await buildClient.catalog(of: host), let game = catalog.games.first else { throw .gameFileNeeded }
        let engines = engineChoices(in: catalog)
        var plan = InstallPlan(game: game, host: host, engines: engines)
        if let choice = await library.item(game.title)?.choice, let current = InstallPlan(game: game, current: choice, on: host, engines: engines) {
            plan = current
            plan.addOns = Set(game.dlc.map(\.digest))
        }
        try await get(plan)
    }

    func friendRoomEntries(for title: TitleID) async -> [FriendRoomEntry] {
        var compatibility: RoomCompatibility?
        var missing: Reason?
        do throws(Reason) {
            compatibility = try await sessions.compatibility(of: title)
        } catch {
            missing = error
        }
        var entries: [FriendRoomEntry] = []
        for room in await rooms.friendRooms() where room.pass.title == title || compatibility?.meets(room.pass.compatibility) == true {
            var unavailable = missing
            if unavailable == nil, case .unavailable(let reason) = await rooms.availability(of: room.pass) { unavailable = reason }
            entries.append(FriendRoomEntry(room: room, isForAnotherGame: room.pass.title != title, mismatch: compatibility?.difference(from: room.pass.compatibility), unavailable: unavailable))
        }
        return entries
    }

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
