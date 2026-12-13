import Foundation
import PotooFakes
import PotooInterface
import Testing

/// The main flows of the design, end to end on fakes.
@Suite(.watchdog(.seconds(20)))
struct FlowTests {
    let game = FakeSamples.lanternValley

    @Test("10.1 add and prepare a game")
    func addAndPrepare() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let state = await phone.installer.state(of: game.title)
        #expect(state.awaitingFirstLaunch && state.preparation == nil && state.launch == .available)
        let steps = await phone.installer.preparations(of: game.title)
        #expect(steps.contains(.building(nil)))
        #expect(steps.contains { if case .downloading = $0 { true } else { false } })
        let installed = try #require(state.current)
        #expect(Set(installed.artifact.chunks(for: phone.info).map(\.digest)).isSubset(of: installed.files.keys))
        #expect(await scenario.host.buildsRun == 1)

        let tablet = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .iPad, cloud: scenario.cloud, hosts: [scenario.host], gpuArchitecture: "apple10")
        try await tablet.installer.prepare(game.title, on: nil)
        await tablet.installer.waitUntilIdle(game.title)
        #expect(await tablet.installer.state(of: game.title).awaitingFirstLaunch)
        #expect(await scenario.host.buildsRun == 1, "the same manifest for another device of the same platform builds nothing")
    }

    @Test("10.1 a failed update leaves the old build launchable")
    func prepareFailures() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let before = await phone.installer.state(of: game.title).current?.request
        await scenario.host.fail(at: "shaders", .buildFailed)
        var choice = try #require(await phone.library.choice(for: game.title))
        choice.update = nil
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { if case .failed = await phone.installer.state(of: game.title).preparation { true } else { false } }
        let failed = await phone.installer.state(of: game.title)
        #expect(failed.preparation == .failed(Reason.buildFailed.with(["step": "shaders"])))
        #expect(failed.current?.request == before)
        #expect(failed.launch == .available)

        phone.storage.setAvailableBytes(10)
        choice.dlc = [game.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { if case .failed(let reason) = await phone.installer.state(of: game.title).preparation { reason.code == Reason.notEnoughSpace.code } else { false } }
        #expect(await phone.installer.reclaimable().contains { $0.title == game.title && $0.kind == .installed })
        #expect(await phone.installer.state(of: game.title).current?.request == before)

        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        #expect(await phone.engine.session(id)?.plan.build.request == before)
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
    }

    @Test("10.1 the engine runtime is the one source of why an installed build can't launch")
    func blockedBuild() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let build = try #require(await phone.installer.state(of: game.title).current)
        #expect(FileManager.default.fileExists(atPath: build.folder.appendingPathComponent("placed").path))
        await phone.engine.block(build, .needsNewerApp)
        #expect(await phone.installer.launchAvailability(of: game.title) == .unavailable(.needsNewerApp))
        await #expect(throws: Reason.needsNewerApp) { try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions()) }
    }

    @Test("10.2 two starts at once launch one session")
    func startRace() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        async let first = try? phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        async let second = try? phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let started = await [first, second].compactMap { $0 }
        #expect(started.count == 1)
        await phone.engine.session(started[0])?.end(.exited)
        await phone.sessions.waitUntilSettled(started[0])
    }

    @Test("10.1 a cancelled update never becomes current, even when its last step finishes")
    func cancelledUpdate() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let old = await phone.installer.state(of: game.title).current?.request
        phone.storage.holdSpaceChecks(true)
        var choice = try #require(await phone.library.choice(for: game.title))
        choice.dlc = [game.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { phone.storage.heldSpaceChecks == 1 }
        await phone.installer.cancel(game.title)
        phone.storage.holdSpaceChecks(false)
        await phone.installer.waitUntilIdle(game.title)
        let state = await phone.installer.state(of: game.title)
        #expect(state.current?.request == old)
        #expect(state.preparation == nil)
    }

    @Test("10.1 a pipeline archive arrives after the build and joins it without a switch")
    func pipelineArchive() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let build = try #require(await phone.installer.state(of: game.title).current)
        let extras = { (build: InstalledBuild?) in Set((build?.files ?? [:]).keys).subtracting(build?.artifact.chunks.map(\.digest) ?? []) }
        try await eventually { extras(await phone.installer.state(of: game.title).current).count == 1 }
        let state = await phone.installer.state(of: game.title)
        #expect(state.current?.request == build.request && state.awaitingFirstLaunch == true)
        #expect(!build.artifact.chunks.contains { $0.role == .pipelines })
    }

    @Test("10.1 a game's cover comes from its host")
    func cover() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let entry = try #require(await phone.library.item(game.title)?.entry)
        let cover = try #require(entry.cover)
        let file = phone.storage.folder(.media).appendingPathComponent("cover")
        try await phone.client.fetchCover(cover, from: entry.host, to: file)
        #expect(try Data(contentsOf: file) == FakeSamples.coverArt(of: game))
    }

    @Test("10.2 a running game changes only the settings its engine can change live")
    func liveSettings() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let frameRate: SettingID = "engine.fake.frame-rate"
        await phone.engine.setLiveSettings([frameRate])
        await #expect(throws: Reason.sessionEnded) { try await phone.sessions.applyLive(.int(60), to: frameRate) }
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        #expect(await phone.sessions.liveSettings() == [frameRate])
        try await phone.sessions.applyLive(.int(60), to: frameRate)
        let refused = await #expect(throws: Reason.self) { try await phone.sessions.applyLive(.bool(true), to: "engine.fake.other") }
        #expect(refused?.code == Reason.unsupported.code)
        #expect(await phone.engine.session(id)?.received.contains(.setting(frameRate, .int(60))) == true)
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        #expect(await phone.sessions.liveSettings().isEmpty)
    }

    @Test("10.1 the engine's cache for a game is offered when space runs short, but not while it plays")
    func engineCache() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        await phone.engine.setCacheBytes(9_000, of: game.title)
        let offer = try #require(await phone.installer.reclaimable().first { $0.kind == .cache })
        #expect(offer.bytes == 9_000 && offer.builds.isEmpty)
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await #expect(throws: Reason.busy) { try await phone.installer.reclaim(offer) }
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
        try await phone.installer.reclaim(offer)
        #expect(await phone.installer.reclaimable().allSatisfy { $0.kind != .cache })
        #expect(await phone.installer.state(of: game.title).current != nil)
    }

    @Test("10.2 start and play")
    func startAndPlay() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await phone.engine.session(id))
        #expect(session.plan.settings["engine.fake.frame-rate"] == .int(30))
        try await eventually { await !phone.installer.state(of: game.title).awaitingFirstLaunch }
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

    @Test("10.2 waiting for a session to settle ends when the waiter is cancelled")
    func cancelledWait() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let id = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let waiter = Task { await phone.sessions.waitUntilSettled(id) }
        waiter.cancel()
        await waiter.value
        await phone.engine.session(id)?.end(.exited)
        await phone.sessions.waitUntilSettled(id)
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
        let old = try #require(await phone.installer.state(of: game.title).current?.request)

        var choice = try #require(await phone.library.choice(for: game.title))
        choice.dlc = [game.dlc[0].digest]
        choice.chosen = Date()
        try await phone.library.choose(choice)
        try await eventually { await phone.installer.state(of: game.title).current?.request != old }
        #expect(await phone.installer.state(of: game.title).fallback?.request == old)
        let updated = await phone.installer.state(of: game.title).current?.request

        await phone.engine.setStartsPlayable(false)
        let quit = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let early = try #require(await phone.engine.session(quit)?.commitSave(Data("before the first frame".utf8)))
        await phone.engine.session(quit)?.end(.exited)
        await phone.sessions.waitUntilSettled(quit)
        #expect(await phone.installer.state(of: game.title).current?.request == updated, "quitting during shader preparation keeps the update")
        #expect(await phone.installer.state(of: game.title).awaitingFirstLaunch)
        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.version.digest != early.digest, "nothing uploads before a first frame")

        await phone.engine.failNextLaunch(Reason.launchFailed.with(["detail": "boot"]))
        let failed = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await phone.sessions.waitUntilSettled(failed)
        let state = await phone.installer.state(of: game.title)
        #expect(state.current?.request == old)
        #expect(!state.awaitingFirstLaunch)
        #expect(await phone.sessions.records(of: game.title).first?.outcome == .launchFailed(Reason.launchFailed.with(["detail": "boot"])))
    }

    @Test("10.4 a save that couldn't upload goes up when a later session reaches its first frame")
    func pendingUpload() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let first = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        await scenario.cloud.setStatus(.unavailable(.offline))
        let commit = try #require(await phone.engine.session(first)?.commitSave(Data("pending".utf8)))
        await scenario.cloud.setStatus(.available(account: "fake-account"))
        await phone.engine.session(first)?.end(.exited)
        await phone.sessions.waitUntilSettled(first)
        #expect(await scenario.cloud.stored(game.title, slot: .primary) == nil)

        await phone.engine.setStartsPlayable(false)
        let next = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        #expect(await scenario.cloud.stored(game.title, slot: .primary) == nil, "nothing uploads before a first frame")
        await phone.engine.session(next)?.becomePlayable()
        #expect(await scenario.cloud.stored(game.title, slot: .primary)?.version.digest == commit.digest)
        #expect(await phone.engine.runningSessions().map(\.evidence.session) == [next])
        await phone.engine.session(next)?.end(.exited)
        await phone.sessions.waitUntilSettled(next)
        #expect(await phone.engine.runningSessions().isEmpty)
    }

    @Test("10.4 every snapshot holds the bytes of the commit it is labelled with")
    func snapshotsMatchTheirCommits() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        try await play(phone) { session in
            for number in 1...50 { await session.commitSave(Data("\(number)".utf8)) }
        }
        let snapshots = await phone.saves.snapshots(of: game.title, slot: .primary)
        #expect(snapshots.count == 50)
        for snapshot in snapshots {
            let bytes = try Data(contentsOf: snapshot.location.appendingPathComponent("save"))
            #expect(FakeDigest.of(bytes) == snapshot.digest, "commit \(snapshot.commit)")
        }
    }

    @Test("10.3 play together")
    func playTogether() async throws {
        let scenario = try await FakeScenario.standard()
        let host = scenario.device
        let friend = try await installedFriend(scenario)

        let build = try #require(await host.installer.state(of: game.title).current)
        let room = try await host.rooms.open(RoomSpec(title: game.title, gameName: game.name, compatibility: build.compatibility(gameplayMods: nil), services: [.npln], capacity: 4))
        #expect(room.kind == .friends(.allFriends))
        #expect(await host.roomServer.isRunning())
        _ = try await host.rooms.invite(FakeScenario.friend, to: room.id)
        let invite = try #require(await scenario.world.messages(RoomInvite.self, for: FakeScenario.friend).last?.content)

        let hostSession = try await host.sessions.start(LaunchRequest(title: game.title, room: .hosting(room.id)), decisions: FakeLaunchDecisions())
        let friendSession = try await friend.sessions.start(LaunchRequest(title: game.title, room: .pass(invite.pass)), decisions: FakeLaunchDecisions())
        let seats = try #require(await host.rooms.state(of: room.id)?.seats)
        #expect(seats.seats.map(\.person) == [FakeScenario.player, FakeScenario.friend])
        #expect(seats.seats.allSatisfy { !$0.accounts.isEmpty }, "every seat lists the accounts its engine gave")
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
        #expect(await friend.rooms.availability(of: invite.pass) == .unavailable(.roomClosed))
        #expect(!(await host.roomServer.isRunning()))
        await friend.sessions.waitUntilSettled(friendSession)
        await host.sessions.waitUntilSettled(hostSession)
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
        #expect(try await mac.saves.check(game.title, slot: .primary, expected: FakeDigest.of(save)) == .ready(SaveDecision(choice: .cloud, against: FakeDigest.of(save))))
        let onMac = try await mac.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: nil))
        #expect(await mac.engine.localSaveData(of: game.title) == save)
        await mac.engine.session(onMac)?.end(.exited)
        await mac.sessions.waitUntilSettled(onMac)
        #expect(await mac.sessions.records(of: game.title).count == 3)
    }

    @Test("10.4 a save the cloud kept from another device is never pulled silently")
    func serverSidePick() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let mac = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        try await mac.installer.prepare(game.title, on: nil)
        await mac.installer.waitUntilIdle(game.title)
        try await play(phone) { await $0.commitSave(Data("a0".utf8)) }
        try await play(phone) { await $0.commitSave(Data("a0".utf8)) }
        try await play(mac) { _ in }
        #expect(await mac.engine.localSaveData(of: game.title) == Data("a0".utf8))

        await scenario.cloud.setStatus(.unavailable(.offline))
        await scenario.cloud.holdLineage(of: mac.info.id, true)
        let away = try await mac.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: .offline))
        let b1 = try #require(await mac.engine.session(away)?.commitSave(Data("b1".utf8)))
        await scenario.cloud.setStatus(.available(account: "fake-account"))

        try await play(phone) { await $0.commitSave(Data("a1".utf8)) }
        await scenario.cloud.serverKeeps(Data("b1".utf8), version: SaveVersion(digest: b1.digest, modified: b1.at, device: mac.info.id), of: game.title)
        let a1 = SaveVersion(digest: FakeDigest.of(Data("a1".utf8)), modified: Date(), device: phone.info.id)
        guard case .ask(.cloudUnknown(_, let local, let cloud)) = try await phone.saves.check(game.title, slot: .primary, expected: nil) else {
            Issue.record("a cloud save without history must be asked about")
            return
        }
        #expect(local?.digest == a1.digest && cloud.digest == b1.digest)
        await scenario.cloud.holdLineage(of: mac.info.id, false)
        try await eventually { (try? await scenario.cloud.lineage(of: game.title, slot: .primary))?.knows(b1.digest) == true }
        guard case .ask(.fork(_, let mine?, let theirs?)) = try await phone.saves.check(game.title, slot: .primary, expected: nil) else {
            Issue.record("two lines of play must be asked about")
            return
        }
        #expect(mine.digest == a1.digest && theirs.digest == b1.digest)
        await mac.engine.session(away)?.end(.exited)
        await mac.sessions.waitUntilSettled(away)

        let chosen = try await phone.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions(saveChoice: .local))
        await phone.engine.session(chosen)?.end(.exited)
        await phone.sessions.waitUntilSettled(chosen)
        let lineage = try await scenario.cloud.lineage(of: game.title, slot: .primary)
        #expect(lineage.heads.count == 1)
        #expect(lineage.heads.first.map(lineage.isClean) == true)
        guard case .ready = try await phone.saves.check(game.title, slot: .primary, expected: nil) else {
            Issue.record("a settled choice must not be asked again")
            return
        }
    }

    @Test("10.4 restoring an older save continues the same line")
    func restoreKeepsOneLine() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        try await play(phone) { await $0.commitSave(Data("x".utf8)) }
        try await play(phone) { await $0.commitSave(Data("y".utf8)) }
        let old = try #require(await phone.saves.snapshots(of: game.title, slot: .primary).first { $0.digest == FakeDigest.of(Data("x".utf8)) })
        try await phone.saves.restore(old)
        let lineage = try await scenario.cloud.lineage(of: game.title, slot: .primary)
        #expect(lineage.heads.count == 1)
        #expect(lineage.heads.first?.origin == .restored)
        try await play(phone) { await $0.commitSave(Data("z".utf8)) }
        #expect(try await scenario.cloud.lineage(of: game.title, slot: .primary).heads.map(\.digest) == [FakeDigest.of(Data("z".utf8))])
    }

    func play(_ device: FakeDevice, _ body: (FakeEngineSession) async -> Void) async throws {
        let id = try await device.sessions.start(LaunchRequest(title: game.title), decisions: FakeLaunchDecisions())
        let session = try #require(await device.engine.session(id))
        await body(session)
        await session.end(.exited)
        await device.sessions.waitUntilSettled(id)
    }

    @Test("10.4 a cloud that hasn't caught up is never used silently")
    func cloudBehind() async throws {
        let scenario = try await FakeScenario.standard()
        let phone = scenario.device
        let mac = try await FakeDevice.make(world: scenario.world, person: FakeScenario.player, deviceClass: .mac, cloud: scenario.cloud, hosts: [scenario.host])
        try await mac.installer.prepare(game.title, on: nil)
        await mac.installer.waitUntilIdle(game.title)

        await scenario.cloud.setStatus(.unavailable(.offline))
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
        await phone.sessions.waitUntilSettled(id)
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
        await #expect(throws: Reason.modDependencyOrder.with(["entry": patch.id.rawValue, "needs": textures.id.rawValue])) {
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
        try await eventually { await phone.installer.state(of: game.title).awaitingFirstLaunch }
        let request = try #require(await scenario.world.messages(BuildRequest.self, for: FakeScenario.hostPerson).last)
        #expect(request.content.manifest.codeMods == patch.files)
        #expect(request.attachments == patch.files)
        await phone.installer.waitUntilIdle(game.title)
    }
}

func installedFriend(_ scenario: FakeScenario, deviceClass: DeviceClass = .mac) async throws -> FakeDevice {
    let game = FakeSamples.lanternValley
    let friend = try await FakeDevice.make(world: scenario.world, person: FakeScenario.friend, deviceClass: deviceClass, cloud: FakeSaveCloud(account: "friend"), hosts: [scenario.host])
    try await friend.library.add(game, from: FakeScenario.hostPerson)
    try await friend.library.choose(try #require(await scenario.device.library.choice(for: game.title)))
    try await friend.installer.prepare(game.title, on: nil)
    await friend.installer.waitUntilIdle(game.title)
    return friend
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
