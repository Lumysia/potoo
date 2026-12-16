import Foundation
import PotooInterface

/// One person's device with every fake wired the way the app's startup wires real parts:
/// system services, the engine registry, the build client, and all nine modules.
public struct FakeDevice: Sendable {
    public let person: PersonID
    public let info: DeviceInfo
    public let storage: FakeStorage
    public let notifier: FakeNotifier
    public let deviceStatus: FakeDeviceStatus
    public let controllers: FakeControllers
    public let engine: FakeEngineRuntime
    public let engines: EngineRegistry
    public let workshopKinds: Registry<WorkshopKind>
    public let client: FakeBuildServiceClient
    public let roomServer: FakeRoomServer
    public let library: FakeGameLibrary
    public let installer: FakeInstaller
    public let settings: FakeSettings
    public let saves: FakeSaves
    public let workshop: FakeWorkshop
    public let rooms: FakeRooms
    public let sessions: FakePlaySessions
    public let media: FakeMedia

    public var system: SystemServices {
        SystemServices(storage: storage, notifier: notifier, device: deviceStatus, controllers: controllers, pictures: FakePlayerPictures(), photos: FakePlayerPhotos())
    }

    /// Sessions on this device for the player in another user slot, sharing everything else.
    public func sessions(as slot: UserSlot, world: FakeWorld) -> FakePlaySessions {
        FakePlaySessions(world: world, person: person, device: info, library: library, installer: installer, saves: saves, settings: settings, overlays: workshop, engines: engines, rooms: rooms, slot: slot)
    }

    /// Adds a game another device has, with the same host and play choice, and installs it, as
    /// a player does on each of their devices: every device keeps its own library.
    public func install(_ game: HostGame, like other: FakeDevice) async throws(Reason) {
        guard let item = await other.library.item(game.title), let choice = item.choice else { throw .notFound }
        try await library.add(game, from: item.entry.host)
        try await library.choose(choice)
        try await installer.prepare(game.title, on: nil)
        await installer.waitUntilIdle(game.title)
    }

    public static func make(world: FakeWorld, person: PersonID, deviceClass: DeviceClass = .iPhone, cloud: FakeSaveCloud, hosts: [FakeBuildHost], gpuArchitecture: String = "applegpu_g17p") async throws(Reason) -> FakeDevice {
        let info = DeviceInfo(id: DeviceID("\(person)-\(deviceClass.rawValue)-\(UUID().uuidString.prefix(4).lowercased())"), deviceClass: deviceClass, os: OSVersion(26, 2), gpuArchitecture: gpuArchitecture)
        let storage = FakeStorage()
        let engine = FakeEngineRuntime(device: info.id, cloud: cloud)
        let engines = try EngineRegistry([EngineDescriptor(id: engine.engine, name: "Fake engine", runtime: engine)])
        let workshopKinds = try Registry(WorkshopKind.standard)
        let client = FakeBuildServiceClient(world: world, person: person, hosts: hosts)
        let roomServer = FakeRoomServer()
        let media = FakeMedia(root: storage.folder(.media))
        let library = FakeGameLibrary(world: world, person: person)
        let workshop = FakeWorkshop(world: world, person: person, platform: deviceClass.platform, kinds: workshopKinds, storage: storage)
        await workshop.use(library)
        let installer = FakeInstaller(world: world, person: person, device: info, library: library, client: client, engines: engines, storage: storage, kinds: workshopKinds, workshop: workshop)
        let settings = FakeSettings(world: world, person: person, deviceClass: deviceClass)
        await settings.register(FakeSamples.appSettings, from: "app", for: nil)
        await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: nil)
        let saves = FakeSaves(engine: engine, cloud: cloud, storage: storage, device: info.id)
        let rooms = FakeRooms(world: world, person: person, device: info, server: roomServer)
        let sessions = FakePlaySessions(world: world, person: person, device: info, library: library, installer: installer, saves: saves, settings: settings, overlays: workshop, engines: engines, rooms: rooms)
        await installer.follow()
        return FakeDevice(
            person: person, info: info, storage: storage, notifier: FakeNotifier(), deviceStatus: FakeDeviceStatus(device: info),
            controllers: FakeControllers(), engine: engine, engines: engines, workshopKinds: workshopKinds,
            client: client, roomServer: roomServer, library: library, installer: installer, settings: settings, saves: saves,
            workshop: workshop, rooms: rooms, sessions: sessions, media: media
        )
    }
}

/// A ready world for previews and quick tests: one build host with the sample catalog, and one
/// person whose phone has Lantern Valley installed and played once.
public struct FakeScenario: Sendable {
    public let world: FakeWorld
    public let host: FakeBuildHost
    public let cloud: FakeSaveCloud
    public let device: FakeDevice
    /// The friend's Mac, in `preview()` only.
    public let friendDevice: FakeDevice?

    public static let player: PersonID = "player"
    public static let friend: PersonID = "friend"
    public static let hostPerson: PersonID = "build-host"

    public static func standard(deviceClass: DeviceClass = .iPhone) async throws(Reason) -> FakeScenario {
        let world = FakeWorld()
        let host = FakeBuildHost(id: hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        await world.befriend(player, hostPerson)
        await world.befriend(player, friend)
        try await host.publish(to: [player, friend])
        let cloud = FakeSaveCloud()
        let device = try await FakeDevice.make(world: world, person: player, deviceClass: deviceClass, cloud: cloud, hosts: [host])
        let game = FakeSamples.lanternValley
        try await device.library.add(game, from: hostPerson)
        try await device.library.choose(PlayChoice(title: game.title, host: hostPerson, base: game.base, update: game.versions.last?.update, chosen: Date()))
        try await device.installer.prepare(game.title, on: nil)
        await device.installer.waitUntilIdle(game.title)
        return FakeScenario(world: world, host: host, cloud: cloud, device: device, friendDevice: nil)
    }

    /// A busy world for interface previews: Lantern Valley played once, Harbor Racers mid-build, a friend playing in an all-friends room the player
    /// can join from the friend's status, and a resource mod from that friend in the workshop.
    public static func preview(deviceClass: DeviceClass = .iPhone) async throws(Reason) -> FakeScenario {
        let base = try await standard(deviceClass: deviceClass)
        let phone = base.device
        let lantern = FakeSamples.lanternValley
        await phone.engine.setLiveSettings(Set(FakeSamples.engineSettings.map(\.id)))
        let first = try await phone.sessions.start(LaunchRequest(title: lantern.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(first)?.commitSave(Data("the first harvest is in".utf8))
        await phone.engine.session(first)?.end(.exited)
        await phone.sessions.waitUntilSettled(first)

        let friend = try await FakeDevice.make(world: base.world, person: Self.friend, deviceClass: .mac, cloud: FakeSaveCloud(account: "friend"), hosts: [base.host])
        try await friend.library.add(lantern, from: hostPerson)
        try await friend.library.choose(PlayChoice(title: lantern.title, host: hostPerson, base: lantern.base, update: lantern.versions.last?.update, chosen: Date()))
        try await friend.installer.prepare(lantern.title, on: nil)
        await friend.installer.waitUntilIdle(lantern.title)
        if let build = await friend.installer.state(of: lantern.title).current {
            let room = try await friend.rooms.open(RoomSpec(title: lantern.title, gameName: lantern.name, compatibility: build.compatibility(gameplayMods: nil), capacity: 4))
            _ = try await friend.sessions.start(LaunchRequest(title: lantern.title, room: .hosting(room.id)), decisions: FakeLaunchDecisions())
        }
        let pack = friend.storage.folder(.temporary).appendingPathComponent("autumn.pak")
        do {
            try FileManager.default.createDirectory(at: pack.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("autumn leaves".utf8).write(to: pack)
        } catch {
            throw Reason(error)
        }
        _ = try await friend.workshop.publish(WorkshopEntry(parts: [WorkshopPart(kind: .resourceMod)], author: Self.friend, name: "Autumn Valley", summary: "Every season is autumn.", games: [lantern.title], published: Date()), files: [pack], to: .people([player]))

        let racers = FakeSamples.harborRacers
        try await phone.library.add(racers, from: hostPerson)
        try await phone.library.choose(PlayChoice(title: racers.title, host: hostPerson, base: racers.base, update: racers.versions.last?.update, chosen: Date()))
        await base.host.hold(true)
        let changes = phone.installer.changes()
        try await phone.installer.prepare(racers.title, on: nil)
        for await title in changes where title == racers.title {
            if await phone.installer.state(of: racers.title).preparation != nil { break }
        }
        return FakeScenario(world: base.world, host: base.host, cloud: base.cloud, device: phone, friendDevice: friend)
    }
}

/// Launch answers fixed in advance, for tests and previews.
public struct FakeLaunchDecisions: LaunchDecisions {
    public var saveChoice: SaveChoice?
    public var proceeds: Bool

    public init(saveChoice: SaveChoice? = .local, proceeds: Bool = true) {
        self.saveChoice = saveChoice
        self.proceeds = proceeds
    }

    public func answer(_ question: SaveQuestion) async -> SaveChoice? {
        saveChoice
    }

    public func proceed(despite warning: Reason) async -> Bool {
        proceeds
    }
}
