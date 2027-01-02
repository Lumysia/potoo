import BurrowCore
import BurrowFake
import Foundation
import GRDB
import PotooFakes
import PotooInterface
import Testing
@testable import PotooPlay

private let lantern = FakeSamples.lanternValley.title

private func module(on device: FakeDevice, engines: EngineRegistry? = nil, overlays: [any LaunchOverlays] = []) throws -> PlaySessionsModule {
    try PlaySessionsModule(database: try DatabaseQueue(), device: device.info, parts: PlaySessionsModule.Parts(
        library: device.library, installer: device.installer, saves: device.saves, settings: device.settings,
        overlays: [device.workshop] + overlays, engines: engines ?? device.engines, rooms: device.rooms
    ))
}

private struct LANMod: LaunchOverlays {
    func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        [LaunchOverlay(entry: "visit", role: .gameFiles, location: URL(fileURLWithPath: "/visit"), needs: ModNeeds(wantsLAN: true))]
    }
}

@MainActor @Suite struct PlayActionTests {
    @Test func aGameThatIsNotReadyHasNoPlayButton() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device)
        guard case .unavailable = await sessions.play(FakeSamples.harborRacers.title) else {
            Issue.record("a game that isn't installed offered Play")
            return
        }
    }

    @Test func anOnlineGameOpensThePlayPanel() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device)
        #expect(await sessions.play(lantern) == .choose(PlayOptions(offline: LaunchRequest(title: lantern, offline: true), together: .unavailable(.noOnlineIdentity), services: [.nex, .npln])))

        let burrow = FakeBurrow(.fresh("Mira"))
        try await burrow.burrow.data.register(DataKinds.all)
        await sessions.connect(burrow.burrow.data, as: PeerDevice(person: burrow.me, device: burrow.thisDevice), directory: burrow.burrow.friends.directory, events: burrow.burrow.events)
        #expect(await sessions.play(lantern) == .choose(PlayOptions(offline: LaunchRequest(title: lantern, offline: true), together: .available, services: [.nex, .npln])))
    }

    @Test func aGameWithoutOnlinePlayStartsDirectly() async throws {
        let scenario = try await FakeScenario.standard()
        let alone = FakeEngineRuntime(device: scenario.device.info.id, cloud: scenario.cloud, capabilities: [.cloudSaves])
        let engines = try EngineRegistry([EngineDescriptor(id: alone.engine, name: "Fake engine", runtime: alone)])
        let sessions = try module(on: scenario.device, engines: engines)
        #expect(await sessions.play(lantern) == .start(LaunchRequest(title: lantern)))
    }

    @Test func aModThatNeedsTheLocalNetworkOffersAPlainStart() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device, overlays: [LANMod()])
        guard case .choose(let options) = await sessions.play(lantern) else {
            Issue.record("expected the Play panel")
            return
        }
        #expect(options.offline.offline)
        let id = try await sessions.start(try #require(options.localNetwork), decisions: FakeLaunchDecisions())
        let plan = try #require(await scenario.device.engine.session(id)?.plan)
        #expect(!plan.offline && plan.online == nil)
    }

    @Test func playOfflineReachesTheEngineWithTheNetworkOff() async throws {
        let scenario = try await FakeScenario.standard()
        let sessions = try module(on: scenario.device)
        guard case .choose(let options) = await sessions.play(lantern) else {
            Issue.record("expected the Play panel")
            return
        }
        let id = try await sessions.start(options.offline, decisions: FakeLaunchDecisions())
        #expect(await scenario.device.engine.session(id)?.plan.offline == true)
    }
}
