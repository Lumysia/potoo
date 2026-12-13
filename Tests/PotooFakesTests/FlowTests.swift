import Foundation
import PotooFakes
import PotooInterface
import Testing

/// The main flows of the design, end to end on fakes.
struct FlowTests {
    let game = FakeSamples.lanternValley

    @Test("10.1 add and prepare a game")
    func addAndPrepare() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let state = await phone.installer.state(of: game.title)
        #expect(state.phase == .installedAwaitingFirstLaunch)
        let phases = await phone.installer.phases(of: game.title)
        #expect(phases.contains(.building(nil)))
        #expect(phases.contains { if case .downloading = $0 { true } else { false } })
        let installed = try #require(state.current)
        #expect(installed.files.count == installed.artifact.chunks(for: phone.info).count)
        #expect(!installed.artifact.chunks(for: phone.info).contains { $0.variant == "apple10" })
        #expect(await scenario.host.buildsRun == 1)

        let tablet = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .iPad, cloud: scenario.cloud, hosts: [scenario.host], gpuFamily: "apple10")
        try await tablet.installer.prepare(game.title, on: nil)
        await tablet.installer.waitUntilIdle(game.title)
        #expect(await tablet.installer.state(of: game.title).phase == .installedAwaitingFirstLaunch)
        #expect(await tablet.installer.state(of: game.title).current?.artifact.chunks(for: tablet.info).contains { $0.variant == "apple10" } == true)
        #expect(await scenario.host.buildsRun == 1, "the same manifest for another device of the same platform builds nothing")
    }

    @Test("10.1 failures keep the old build")
    func prepareFailures() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let before = await phone.installer.state(of: game.title).current
        await scenario.host.fail(at: "shaders", Reason("shader-compile-failed"))
        var choice = try #require(await phone.library.choice(for: game.title))
        choice.update = nil
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { if case .failed = await phone.installer.state(of: game.title).phase { true } else { false } }
        let failed = await phone.installer.state(of: game.title)
        #expect(failed.phase == .failed(Reason("shader-compile-failed", ["step": "shaders"])))
        #expect(failed.current == before)

        phone.storage.setAvailableBytes(10)
        choice.dlc = [game.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { await phone.installer.state(of: game.title).phase == .failed(.notEnoughSpace) }
        #expect(await phone.installer.state(of: game.title).current == before)
    }

    @Test("10.2 start and play")
    func startAndPlay() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await phone.engine.session(id))
        #expect(session.plan.settings["engine.fake.frame-rate"] == .int(30))
        #expect(session.plan.saves.uploadsAllowed == false, "a build that has not played yet uploads nothing")
        try await eventually { await phone.installer.state(of: game.title).phase == .playable }
        try await eventually { await scenario.world.statuses(PlayingStatus.self).contains { $0.device == phone.info.id } }

        await session.commitSave(Data("day 1".utf8))
        await session.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        await session.end(.crashed(nil))
        await phone.sessions.settleUnfinished()

        let records = await phone.sessions.records(of: game.title)
        #expect(records.count == 1)
        #expect(records.first?.outcome == .exited)
        #expect(records.first?.lastSave?.number == 1)
        #expect(await phone.saves.snapshots(of: game.title, slot: .primary).map(\.commit) == [1])
        #expect(await scenario.world.statuses(PlayingStatus.self).isEmpty)
        #expect(await phone.sessions.current() == nil)
    }

    @Test("10.2 a killed session is settled once at the next launch")
    func killedSession() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await phone.engine.session(id))
        await session.commitSave(Data("before the kill".utf8))
        await session.kill()
        await phone.sessions.waitUntilSettled(id)
        #expect(await phone.sessions.records(of: game.title).isEmpty)

        await phone.sessions.settleUnfinished()
        await phone.sessions.settleUnfinished()
        let records = await phone.sessions.records(of: game.title)
        #expect(records.count == 1)
        #expect(records.first?.outcome == .killed)
        #expect(records.first?.lastSave?.number == 1)
    }

    @Test("10.2 a new build that fails before its first frame rolls back")
    func firstLaunchRollback() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let first = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(first)?.end(.exited)
        await phone.sessions.waitUntilSettled(first)
        let old = try #require(await phone.installer.state(of: game.title).current)

        var choice = try #require(await phone.library.choice(for: game.title))
        choice.dlc = [game.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { await phone.installer.state(of: game.title).phase == .installedAwaitingFirstLaunch }
        #expect(await phone.installer.state(of: game.title).fallback == old)

        await phone.engine.failNextLaunch(Reason("boot-failed"))
        let failed = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.sessions.waitUntilSettled(failed)
        let state = await phone.installer.state(of: game.title)
        #expect(state.current == old)
        #expect(state.phase == .playable)
        #expect(await phone.sessions.records(of: game.title).first?.outcome == .launchFailed(Reason("boot-failed")))
    }

    @Test("10.3 play together")
    func playTogether() async throws {
        let scenario = try await FakeScenario.standard()
        let host = scenario.device
        let friend = try await FakeDevice.make(world: scenario.world, person: FakeScenario.friend, deviceClass: .mac, cloud: FakeSaveCloud(account: "friend"), hosts: [scenario.host])
        try await friend.library.add(game, from: FakeScenario.hostPerson)
        try await friend.library.choose(try #require(await host.library.choice(for: game.title)))
        try await friend.installer.prepare(game.title, on: nil)
        await friend.installer.waitUntilIdle(game.title)

        let build = try #require(await host.installer.state(of: game.title).current)
        let room = try await host.rooms.open(RoomSpec(title: game.title, gameName: game.name, compatibility: build.compatibility(gameplayMods: nil), services: [.npln], capacity: 4))
        #expect(await host.roomServer.isRunning())
        _ = try await host.rooms.invite(FakeScenario.friend, to: room.id)
        let invite = try #require(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).last?.content)

        let hostSession = try await host.sessions.start(LaunchRequest(title: game.title, room: .hosting(room.id)), decisions: FakeLaunchDecisions())
        let friendSession = try await friend.sessions.start(LaunchRequest(title: game.title, room: .invited(invite)), decisions: FakeLaunchDecisions())
        let seats = try #require(await host.rooms.state(of: room.id)?.seats)
        #expect(seats.seats.map(\.person) == [FakeScenario.player, FakeScenario.friend])
        #expect(await host.roomServer.configuration?.seats == seats)
        #expect(await friend.engine.session(friendSession)?.plan.online?.seat == 2)

        let hostEngine = try #require(await host.engine.session(hostSession))
        let friendEngine = try #require(await friend.engine.session(friendSession))
        await hostEngine.emit(Packet(from: 0, to: nil, payload: Data("hello".utf8)))
        await friendEngine.emit(Packet(from: 0, to: 1, payload: Data("hi".utf8)))
        try await eventually { await friendEngine.receivedPackets.map(\.payload) == [Data("hello".utf8)] }
        try await eventually { await hostEngine.receivedPackets.map(\.payload) == [Data("hi".utf8)] }
        let diagnostics = try #require(await host.rooms.diagnostics(of: room.id))
        #expect(diagnostics.silentPairs(among: [1, 2]).isEmpty)
        #expect(diagnostics.matched == true)
        let edited = try #require(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).last?.content)
        #expect(edited.state == .open(players: 2, capacity: 4))

        await friendEngine.end(.exited)
        try await eventually { await host.rooms.state(of: room.id)?.seats.seats.count == 1 }
        await hostEngine.end(.exited)
        await host.rooms.close(room.id)
        #expect(await friend.rooms.availability(of: invite) == .unavailable(Reason("room-closed")))
        #expect(!(await host.roomServer.isRunning()))
    }

    @Test("10.4 continue on another device")
    func continueElsewhere() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let mac = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        let first = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.engine.session(first)?.end(.exited)
        await phone.sessions.waitUntilSettled(first)

        let second = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let save = Data("harvest on the phone".utf8)
        await phone.engine.session(second)?.commitSave(save)
        await phone.engine.session(second)?.end(.exited)
        await phone.sessions.waitUntilSettled(second)

        try await mac.installer.prepare(game.title, on: nil)
        await mac.installer.waitUntilIdle(game.title)
        #expect(try await mac.saves.check(game.title, slot: .primary, expected: FakeDigest.of(save)) == .ready(.cloud))
        let onMac = try await mac.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: nil))
        #expect(await mac.engine.localSaveData(of: game.title) == save)
        await mac.engine.session(onMac)?.end(.exited)
        await mac.sessions.waitUntilSettled(onMac)
        #expect(await mac.sessions.records(of: game.title).count == 3)
    }

    @Test("10.4 a cloud that hasn't caught up is never used silently")
    func cloudBehind() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let mac = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        try await mac.installer.prepare(game.title, on: nil)
        await mac.installer.waitUntilIdle(game.title)

        await scenario.cloud.setStatus(.unavailable(Reason("no-network")))
        let offline = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: .offline))
        await phone.engine.session(offline)?.commitSave(Data("offline progress".utf8))
        await phone.engine.session(offline)?.end(.exited)
        await phone.sessions.waitUntilSettled(offline)
        await scenario.cloud.setStatus(.available(account: "fake-account"))

        await #expect(throws: Reason.cancelled) {
            try await mac.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: nil))
        }
        let played = try await mac.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: .offline))
        #expect(await mac.engine.session(played)?.plan.saves == .localOnly)
        await mac.engine.session(played)?.end(.exited)
    }

    @Test("10.5 achievements from committed saves")
    func achievements() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await phone.engine.session(id))
        await session.commitSave(Data("the first harvest is in".utf8))
        try await eventually { await phone.achievements.achievements(of: game.title).first { $0.definition.id == "first-harvest" }?.unlocked != nil }
        let lighthouse = await phone.achievements.achievements(of: game.title).first { $0.definition.id == "lighthouse" }
        #expect(lighthouse?.unlocked == nil)
        #expect(lighthouse?.definition.hidden == true)

        await phone.achievements.catchUp()
        #expect(await scenario.world.records(AchievementUnlock.self, of: FakeScenario.player).count == 1)
        try await phone.achievements.share("first-harvest", of: game.title)
        try await phone.achievements.share("first-harvest", of: game.title)
        let shares = await scenario.world.messages(AchievementShare.self, for: FakeScenario.friend)
        #expect(shares.map(\.content.achievement) == ["first-harvest"])
        await session.end(.exited)
    }

    @Test("10.6 mods from the workshop")
    func modsAndWorkshop() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let author = try await FakeDevice.make(world: scenario.world, person: FakeScenario.friend, deviceClass: .mac, cloud: FakeSaveCloud(account: "friend"), hosts: [scenario.host])
        let files = author.storage.folder(.temporary)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("night textures".utf8).write(to: files.appendingPathComponent("night.pak"))
        try Data("patch: faster boats".utf8).write(to: files.appendingPathComponent("boats.ips"))
        let textures = try await author.workshop.publish(WorkshopEntry(kind: .resourceMod, author: FakeScenario.friend, name: "Night Sky", games: [game.title], files: [], published: Date()), files: [files.appendingPathComponent("night.pak")], to: .people([FakeScenario.player]))
        let patch = try await author.workshop.publish(WorkshopEntry(kind: .codePatch, author: FakeScenario.friend, name: "Fast Boats", games: [game.title], dependencies: [textures.id], files: [], published: Date()), files: [files.appendingPathComponent("boats.ips")], to: .people([FakeScenario.player]))

        try await phone.workshop.subscribe(textures.id)
        try await phone.workshop.subscribe(patch.id)
        let build = try #require(await phone.installer.state(of: game.title).current?.artifact.gameBuild)
        await #expect(throws: Reason("dependency-order", ["entry": patch.id.rawValue, "needs": textures.id.rawValue])) {
            try await phone.workshop.modSet([patch.id, textures.id], for: game.title, build: build)
        }

        var choice = try #require(await phone.library.choice(for: game.title))
        choice.mods = try await phone.workshop.modSet([textures.id], for: game.title, build: build)
        choice.chosen = Date()
        try await phone.library.choose(choice)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        #expect(await phone.engine.session(id)?.plan.overlays.map(\.entry) == [textures.id])
        #expect(await scenario.host.buildsRun == 1, "a resource mod needs no rebuild")
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)

        choice.mods = try await phone.workshop.modSet([textures.id, patch.id], for: game.title, build: build)
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { await scenario.host.buildsRun == 2 }
        try await eventually { await phone.installer.state(of: game.title).phase == .installedAwaitingFirstLaunch }
        let request = try #require(await scenario.world.messages(BuildRequest.self, for: FakeScenario.hostPerson).last)
        #expect(request.content.manifest.codeMods == patch.files)
        #expect(request.attachments == patch.files)
    }
}

func eventually(timeout: Duration = .seconds(5), _ condition: () async -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !(await condition()) {
        guard clock.now < deadline else {
            Issue.record("condition not met within \(timeout)")
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}
