import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface

public actor TestStacks: PlayerStacks {
    public nonisolated let players: any Players
    public nonisolated let photos: any PlayerPhotos
    public nonisolated let ownerCheck = FakeOwnerCheck()
    public nonisolated var owner: any OwnerCheck { ownerCheck }
    public nonisolated let photosFolder: URL
    public nonisolated let games: any GamesStorage
    public nonisolated let deviceData = FakeDeviceData()
    public nonisolated var data: any DeviceData { deviceData }
    public nonisolated let thisMac: (any ThisMacHost)?
    private let world = FakeWorld()
    private let deviceClass: DeviceClass
    private let adjust: @MainActor @Sendable (inout AppServices) -> Void
    private let make: (@Sendable (Player) async throws(Reason) -> AppServices)?
    private var devices: [PlayerID: FakeDevice] = [:]
    public private(set) var openCount = 0
    public private(set) var closeCount = 0
    public private(set) var closesKeepingDownloads = 0
    public private(set) var restCount = 0
    public private(set) var erased: [PlayerID] = []
    public private(set) var forgotten: [PlayerID] = []
    public private(set) var erasedSaves: [UserSlot] = []
    public private(set) var settingUp: [PlayerID] = []
    private let setup: (any Setup)?
    private var forgetting: [PlayerID: Result<Bool, Reason>] = [:]

    public init(players: [Player], deviceClass: DeviceClass = .iPhone, guide: GuideProgress = .inUse, games: any GamesStorage = FakeGamesStorage(), setup: (any Setup)? = nil, thisMac: (any ThisMacHost)? = nil, services: (@Sendable (Player) async throws(Reason) -> AppServices)? = nil, adjusting adjust: @escaping @MainActor @Sendable (inout AppServices) -> Void = { _ in }) {
        self.players = FakePlayers(players, guide: guide)
        self.games = games
        self.thisMac = thisMac
        let photos = FakePlayerPhotos()
        self.photos = photos
        photosFolder = photos.folder
        self.deviceClass = deviceClass
        self.adjust = adjust
        make = services
        self.setup = setup
    }

    public func device(of player: PlayerID) -> FakeDevice? {
        devices[player]
    }

    @MainActor
    private func burrow(for player: Player) -> Opened {
        guard player.person != nil else { return FakeBurrow.open(needsSetup: true) }
        let fake = FakeBurrow()
        fake.fileRoots = [AppFolder.pictures.rawValue: photosFolder]
        return .ready(fake.burrow)
    }

    @MainActor
    private func services(on device: FakeDevice, for player: Player) -> AppServices {
        var services = TestWorld.services(on: device, burrow: burrow(for: player), player: player, players: players)
        adjust(&services)
        return services
    }

    public func open(_ player: Player) async throws(Reason) -> OpenedPlayer {
        openCount += 1
        if let make {
            return OpenedPlayer(services: try await make(player)) { [weak self] keeping in await self?.closed(keepingDownloads: keeping) }
        }
        let device: FakeDevice
        if let existing = devices[player.id] {
            device = existing
        } else {
            device = player.isOnline
                ? try await FakeScenario.standard(deviceClass: deviceClass).device
                : try await FakeDevice.make(world: world, person: PersonRef(player.id.rawValue), deviceClass: deviceClass, cloud: FakeSaveCloud(), hosts: [])
            devices[player.id] = device
        }
        let services = await services(on: device, for: player)
        return OpenedPlayer(services: services) { [weak self] keeping in
            for room in await services.rooms.joined() { await services.rooms.leave(room) }
            await self?.closed(keepingDownloads: keeping)
        }
    }

    public func setUp(_ player: PlayerID) async throws(Reason) -> any Setup {
        settingUp.append(player)
        if let setup { return setup }
        guard case .needsSetup(let setup) = await FakeBurrow.open(needsSetup: true) else { throw .unexpected }
        return setup
    }

    public func rest() {
        restCount += 1
    }

    public func setForgetting(_ result: Result<Bool, Reason>, of player: PlayerID) {
        forgetting[player] = result
    }

    public func forget(_ player: PlayerID) async throws(Reason) -> Bool {
        let removed = try forgetting[player, default: .success(true)].get()
        forgotten.append(player)
        return removed
    }

    public func eraseSaves(of player: Player) async throws(Reason) {
        erasedSaves.append(player.slot)
        try await devices[player.id]?.saves.eraseSaves(of: player.slot)
    }

    public func erase(_ player: PlayerID) async throws(Reason) {
        erased.append(player)
        devices[player] = nil
    }

    private func closed(keepingDownloads: Bool) {
        closeCount += 1
        if keepingDownloads { closesKeepingDownloads += 1 }
    }
}
