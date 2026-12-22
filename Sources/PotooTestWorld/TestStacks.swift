import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import BurrowFake
import enum BurrowCore.Opened

/// A device's players on fakes: each player opens on a fake device of their own: an online
/// player on the standard scenario's (games installed, friends), a local one on an empty one. Counts what was opened and closed, so tests see that a switch closes everything.
public actor TestStacks: PlayerStacks {
    public nonisolated let players: any Players
    public nonisolated let photos: any PlayerPhotos
    /// The folder the photos are kept in, which the players' fake Burrow also reads files from.
    public nonisolated let photosFolder: URL
    public nonisolated let games: any GamesStorage
    private let world = FakeWorld()
    private let deviceClass: DeviceClass
    private let make: (@Sendable (Player) async throws(Reason) -> AppServices)?
    private var devices: [PlayerID: FakeDevice] = [:]
    public private(set) var openCount = 0
    public private(set) var closeCount = 0
    public private(set) var erased: [PlayerID] = []
    public private(set) var forgotten: [PlayerID] = []
    public private(set) var erasedSaves: [UserSlot] = []
    private var forgetting: [PlayerID: Result<Bool, Reason>] = [:]

    /// `services` builds a player's services instead of the default fake devices, for a
    /// screen that needs a particular world.
    public init(players: [Player], deviceClass: DeviceClass = .iPhone, games: any GamesStorage = FakeGamesStorage(), services: (@Sendable (Player) async throws(Reason) -> AppServices)? = nil) {
        self.players = FakePlayers(players)
        self.games = games
        let photos = FakePlayerPhotos()
        self.photos = photos
        photosFolder = photos.folder
        self.deviceClass = deviceClass
        make = services
    }

    /// The fake device a player's part runs on, once they opened.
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

    public func open(_ player: Player) async throws(Reason) -> OpenedPlayer {
        openCount += 1
        if let make {
            return OpenedPlayer(services: try await make(player)) { [weak self] in await self?.closed() }
        }
        let device: FakeDevice
        if let existing = devices[player.id] {
            device = existing
        } else {
            device = player.isOnline
                ? try await FakeScenario.standard(deviceClass: deviceClass).device
                : try await FakeDevice.make(world: world, person: PersonID(player.id.rawValue), deviceClass: deviceClass, cloud: FakeSaveCloud(), hosts: [])
            devices[player.id] = device
        }
        let services = await TestWorld.services(on: device, burrow: await burrow(for: player), player: player, players: players)
        return OpenedPlayer(services: services) { [weak self] in
            for room in await services.rooms.joined() { await services.rooms.leave(room) }
            await self?.closed()
        }
    }

    /// What forgetting a player's closed identity gives: whether no list names this device any
    /// more, or why it is refused.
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

    private func closed() {
        closeCount += 1
    }
}
