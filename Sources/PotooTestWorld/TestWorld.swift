import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBell
import PotooBurrow
import PotooFakes
import PotooInterface

public enum TestWorld {
    public enum World: String, Sendable, CaseIterable {
        case empty
        case standard
        case preview
    }

    public static func services(_ world: World, deviceClass: DeviceClass) async throws(Reason) -> AppServices {
        switch world {
        case .empty:
            let fakes = FakeWorld()
            let host = FakeBuildHost(id: FakeScenario.hostPerson, name: "Studio Mac", world: fakes, catalog: FakeSamples.catalog())
            await fakes.befriend(FakeScenario.player, FakeScenario.hostPerson)
            try await host.publish(to: [FakeScenario.player])
            return services(on: try await FakeDevice.make(world: fakes, person: FakeScenario.player, deviceClass: deviceClass, cloud: FakeSaveCloud(), hosts: [host]), burrow: FakeBurrow.open(needsSetup: true))
        case .standard:
            return services(on: try await FakeScenario.standard(deviceClass: deviceClass).device)
        case .preview:
            return services(on: try await FakeScenario.preview(deviceClass: deviceClass).device)
        }
    }

    public static func services(on device: FakeDevice, burrow: Opened = FakeBurrow.open(), player: Player = TestWorld.player, players: (any Players)? = nil, saveSync: (any SaveSync)? = FakeSaveSync(), platforms: GamePlatforms = GamePlatforms(), bell: BellPlace? = nil, bellRelay: BellRelay? = nil, voice: (any Voice)? = nil, sharing: (any GameSharing)? = nil, soundTesting: (any SoundTesting)? = nil) -> AppServices {
        AppServices(
            platforms: platforms,
            library: device.library,
            installer: device.installer,
            engines: device.engines,
            buildClient: device.client,
            sessions: device.sessions,
            saves: device.saves,
            saveSync: saveSync,
            rooms: device.rooms,
            records: FakeGameRecords(me: FakeScenario.player),
            workshop: device.workshop,
            workshopKinds: device.workshopKinds,
            settings: device.settings,
            system: device.system,
            burrow: burrow,
            player: player.id,
            slot: player.slot,
            players: players ?? FakePlayers([player]),
            usesBuildHosts: true,
            bell: bell,
            bellRelay: bellRelay,
            voice: voice,
            sharing: sharing,
            soundTesting: soundTesting,
            systemFiles: FakeSystemFiles(),
            gameSigning: FakeGameSigning(),
            cheats: FakeCheatLibrary(),
            amiibo: FakeAmiiboLibrary()
        )
    }

    public static let player = Player(id: "player-1", name: "Player 1", avatar: PlayerAvatar(animal: "cat", color: "blue"), added: Date(timeIntervalSince1970: 0))
}
