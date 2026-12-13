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
    public let ruleSources: Registry<AchievementRuleSource>
    public let client: FakeBuildServiceClient
    public let roomServer: FakeRoomServer
    public let library: FakeGameLibrary
    public let installer: FakeInstaller
    public let settings: FakeSettings
    public let saves: FakeSaves
    public let workshop: FakeWorkshop
    public let rooms: FakeRooms
    public let sessions: FakePlaySessions
    public let achievements: FakeAchievements
    public let media: FakeMedia

    public var system: SystemServices {
        SystemServices(storage: storage, notifier: notifier, device: deviceStatus, controllers: controllers)
    }

    public static func make(world: FakeWorld, person: PersonID, deviceClass: DeviceClass = .iPhone, cloud: FakeSaveCloud, hosts: [FakeBuildHost], gpuFamily: String = "apple9") async throws(Reason) -> FakeDevice {
        let info = DeviceInfo(id: DeviceID("\(person)-\(deviceClass.rawValue)-\(UUID().uuidString.prefix(4).lowercased())"), deviceClass: deviceClass, os: OSVersion(26, 2), gpuFamily: gpuFamily)
        let storage = FakeStorage()
        let engine = FakeEngineRuntime(device: info.id, cloud: cloud)
        let engines = try EngineRegistry([EngineDescriptor(id: engine.engine, name: "Fake engine", runtime: engine)])
        let workshopKinds = try Registry(WorkshopKind.standard)
        let ruleSources = try Registry([FakeSamples.keywordRules])
        let client = FakeBuildServiceClient(world: world, person: person, hosts: hosts)
        let roomServer = FakeRoomServer()
        let library = FakeGameLibrary(world: world, person: person)
        let workshop = FakeWorkshop(world: world, person: person, platform: deviceClass.platform, kinds: workshopKinds, storage: storage)
        await workshop.use(library)
        let installer = FakeInstaller(world: world, person: person, device: info, library: library, client: client, storage: storage, kinds: workshopKinds, workshop: workshop)
        let settings = FakeSettings(world: world, person: person, deviceClass: deviceClass)
        await settings.register(FakeSamples.appSettings, from: "app", for: nil)
        await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: nil)
        let saves = FakeSaves(engine: engine, cloud: cloud, storage: storage)
        let rooms = FakeRooms(world: world, person: person, device: info, server: roomServer)
        let sessions = FakePlaySessions(world: world, person: person, device: info, library: library, installer: installer, saves: saves, settings: settings, overlays: workshop, engines: engines, rooms: rooms)
        let achievements = FakeAchievements(world: world, person: person, saves: saves, installer: installer, sources: ruleSources)
        await installer.follow()
        await achievements.follow()
        return FakeDevice(
            person: person, info: info, storage: storage, notifier: FakeNotifier(), deviceStatus: FakeDeviceStatus(device: info),
            controllers: FakeControllers(), engine: engine, engines: engines, workshopKinds: workshopKinds, ruleSources: ruleSources,
            client: client, roomServer: roomServer, library: library, installer: installer, settings: settings, saves: saves,
            workshop: workshop, rooms: rooms, sessions: sessions, achievements: achievements, media: FakeMedia(world: world, person: person)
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

    public static let player: PersonID = "player"
    public static let friend: PersonID = "friend"
    public static let hostPerson: PersonID = "build-host"

    public static func standard(deviceClass: DeviceClass = .iPhone) async throws(Reason) -> FakeScenario {
        let world = FakeWorld()
        let host = FakeBuildHost(id: hostPerson, name: "Studio Mac", world: world, catalog: FakeSamples.catalog(), rules: [FakeSamples.lanternValley.title: try FakeSamples.lanternValleyRules()])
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
        return FakeScenario(world: world, host: host, cloud: cloud, device: device)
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
