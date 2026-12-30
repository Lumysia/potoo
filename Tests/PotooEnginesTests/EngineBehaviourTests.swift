import EngineStandIns
import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooTestSupport
import Testing

/// What every engine's games do for the app and the player, whichever engine made them.
@Suite(.serialized, .timeLimit(.minutes(2))) struct EngineBehaviourTests {
    private let mine = SavePart.player(.primary)

    enum Ending: String, CaseIterable {
        case quit = "frame exit:0"
        case earlyQuit = "exit:0"
        case crash = "frame crash"
        case earlyCrash = "crash"
        case kill = "frame kill"

        func matches(_ outcome: SessionOutcome?) -> Bool {
            switch (self, outcome) {
            case (.quit, .exited), (.earlyQuit, .exited), (.crash, .crashed), (.earlyCrash, .launchFailed), (.kill, .killed): true
            default: false
            }
        }
    }

    @Test(arguments: Engine.allCases, Ending.allCases) func aGameEndsOnceTheWayItDid(_ engine: Engine, _ ending: Ending) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        let events = try await bench.play(ending.rawValue, on: engine, in: app)
        #expect(events.compactMap(\.outcome).count == 1)
        #expect(ending.matches(events.outcome), "\(String(describing: events.outcome))")
        #expect(events.isPlayable == ending.rawValue.hasPrefix("frame"))
    }

    @Test(arguments: Engine.allCases) func aStandInEndsWithTheTestThatLeftIt(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        let plan = try bench[engine].plan("frame go:never"), session = try await app[engine].start(plan)
        for await event in session.events() where event.isPlayable { break }
        let game = try #require(bench.game(of: plan.id, on: engine))
        bench.remove()
        try await eventually { kill(game, 0) != 0 }
    }

    @Test(arguments: Engine.allCases) func aGamePlaysOnFromTheOneStoreAndPutsItsSaveBack(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        try await bench.put("day1", in: app)
        let first = try await bench.play("frame save:day2 exit:0", on: engine, in: app)
        #expect(bench[engine].read("loaded") == "day1")
        #expect(first.commits.map(\.part) == [mine])
        #expect(first.commits.map(\.number) == [1])
        #expect(try await bench.save(in: app) == "day2")

        let second = try await bench.play("frame save:day3 exit:0", on: engine, in: app)
        #expect(bench[engine].read("loaded") == "day2")
        #expect(second.commits.map(\.number) == [2])
        for evidence in await app[engine].unsettledSessions() { await app[engine].forget(evidence.session) }
        let third = try await bench.play("frame save:day4 exit:0", on: engine, in: app)
        #expect(third.commits.map(\.number) == [3], "a forgotten session's numbers are not given out again")
    }

    @Test(arguments: Engine.allCases) func aRestoredSaveIsTheOnePlayed(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        _ = try await bench.play("frame save:day2 exit:0", on: engine, in: app)
        try await bench.put("restored", in: app)
        _ = try await bench.play("frame exit:0", on: engine, in: app)
        #expect(bench[engine].read("loaded") == "restored")
        #expect(try await bench.save(in: app) == "restored")
    }

    @Test(arguments: Engine.withDeviceSaves) func thePlayersAndTheDevicesSavesStayApart(_ engine: Engine) async throws {
        let bench = try Bench(keeping: [.player, .device]), app = bench.app()
        defer { bench.remove() }
        try await bench.put("resident", in: app)
        try await bench.put("island", as: .device, in: app)
        let events = try await bench.play("frame save:moved device:grown exit:0", on: engine, in: app)
        #expect(bench[engine].read("loaded") == "residentisland")
        #expect(Set(events.commits.map(\.part)) == [mine, .device])
        #expect(try await bench.save(in: app) == "moved")
        #expect(try await bench.save(.device, in: app) == "grown")
    }

    @Test(arguments: Engine.withDeviceSaves) func aGameWithOnlyADeviceSaveReadsItAsTheOneSave(_ engine: Engine) async throws {
        let bench = try Bench(keeping: [.device]), app = bench.app()
        defer { bench.remove() }
        try await bench.put("island", as: .device, in: app)
        let events = try await bench.play("frame save:house exit:0", on: engine, in: app)
        #expect(bench[engine].read("loaded") == "island")
        #expect(events.commits.map(\.part) == [.device])
        #expect(try await bench.save(.device, in: app) == "house")
    }

    @Test(arguments: Engine.withDeviceSaves, Engine.withDeviceSaves) func aSaveMadeInOneEngineGoesOnInAnother(_ first: Engine, _ second: Engine) async throws {
        let bench = try Bench(keeping: [.player, .device]), app = bench.app()
        defer { bench.remove() }
        let one = try await bench.play("frame save:day1 device:tent exit:0", on: first, in: app)
        let two = try await bench.play("frame save:day2 exit:0", on: second, in: app)
        #expect(bench[second].read("loaded") == "day1tent")
        let three = try await bench.play("frame device:house exit:0", on: first, in: app)
        #expect(bench[first].read("loaded") == "day2tent")
        #expect(try await bench.save(in: app) == "day2")
        #expect(try await bench.save(.device, in: app) == "house")
        #expect((one + two + three).commits.map(\.number) == [1, 2, 3, 4], "one count for the game, whichever engine plays it")
    }

    @Test(arguments: Engine.allCases) func everySaveOfARunningGameIsKeptByItsNumber(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        _ = try await bench.play("frame save:day2 go:second save:day3 wait", on: engine, in: app) { event, session in
            guard let commit = event.commit else { return }
            guard commit.number == 2 else { return bench[engine].go("second") }
            for (number, text) in [(1, "day2"), (2, "day3")] {
                let copy = bench.root.appendingPathComponent("copy-\(number)", isDirectory: true)
                try await app[engine].snapshotSave(of: Bench.title, part: mine, commit: number, to: copy)
                #expect(ShelfOfSaves.text(in: SaveCopy.save(in: copy)) == text)
            }
            await #expect(throws: Reason.self) { try await app[engine].snapshotSave(of: Bench.title, part: mine, commit: 3, to: bench.root.appendingPathComponent("copy-3")) }
            try await session.send(.stop)
        }
    }

    @Test(arguments: Engine.allCases) func aGameStoppedByTheAppEndedAsAsked(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        var asked = ContinuousClock.now
        let events = try await bench.play("frame wait", on: engine, in: app) { event, session in
            guard event.isPlayable else { return }
            asked = .now
            try await session.send(.stop)
        }
        #expect(events.outcome == .exited)
        #expect(ContinuousClock.now - asked < .seconds(6), "it ended by itself, not because it was asked")
    }

    @Test(arguments: Engine.allCases) func whoAsksLateHearsTheWholeStory(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        let session = try await app[engine].start(bench[engine].plan("frame save:day2 exit:0"))
        var heard: [EngineEvent] = [], again: [EngineEvent] = []
        for await event in session.events() { heard.append(event) }
        for await event in session.events() { again.append(event) }
        #expect(heard.count == 4)
        #expect(heard == again)
    }

    @Test(arguments: Engine.allCases) func aGameThatOutlivesTheAppIsFollowedAndSettledOnce(_ engine: Engine) async throws {
        let bench = try Bench()
        defer { bench.remove() }
        let plan = try bench[engine].plan("frame save:day2 go:next save:day3 exit:0")
        var first: Bench.App? = bench.app()
        let started = try await first?[engine].start(plan)
        for await event in try #require(started).events() where event.commit != nil { break }
        weak let gone: AnyObject? = first?[engine] as AnyObject?
        first = nil
        try await eventually { gone == nil }

        let app = bench.app()
        #expect(await app[engine].unsettledSessions().isEmpty)
        let found = try #require(await app[engine].runningSessions().first)
        #expect(found.evidence.session == plan.id)
        #expect(found.evidence.playable != nil)
        #expect(found.evidence.commits.map(\.number) == [1])
        bench[engine].go()
        var events: [EngineEvent] = []
        for await event in found.session.events() { events.append(event) }
        #expect(events.commits.map(\.number) == [1, 2])
        #expect(events.outcome == .exited)
        #expect(try await bench.save(in: app) == "day3")
        try await eventually { await app[engine].runningSessions().isEmpty }

        let evidence = await bench.app()[engine].unsettledSessions()
        #expect(evidence.map(\.session) == [plan.id])
        #expect(evidence.first?.commits.map(\.number) == [1, 2])
        #expect(evidence.first?.outcome == .exited)
        await app[engine].forget(plan.id)
        #expect(await app[engine].unsettledSessions().isEmpty)
    }

    @Test(arguments: Engine.allCases) func oneGameAtATimeAndItsCacheStaysMeanwhile(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        try await bench.put("day1", in: app)
        _ = try await bench.play("frame wait", on: engine, in: app) { event, session in
            guard event.isPlayable else { return }
            let another = SessionPlan(build: bench[engine].build, userSlot: .primary, users: [:], saves: .localOnly)
            await #expect(throws: Reason.busy) { try await app[engine].start(another) }
            await #expect(throws: Reason.busy) { try await app[engine].clearCache(of: Bench.title) }
            try await session.send(.stop)
        }
        try await app[engine].clearCache(of: Bench.title)
        #expect(await app[engine].cacheBytes(of: Bench.title) == 0)
        #expect(try await bench.save(in: app) == "day1")
    }

    @Test(arguments: Engine.allCases) func aCloudThatChangedSinceTheCheckRefusesTheStart(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        try await bench.put("day1", in: app)
        let cloud = bench.root.appendingPathComponent("cloud", isDirectory: true)
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let saves = SavePlan(starts: [mine: SaveStart(choice: .cloud, against: "older")], cloud: SaveCloudPlace(folder: cloud, people: [.primary: "ana"], device: nil))
        let plan = try bench[engine].plan("frame save:day2 exit:0", saves: saves)
        await #expect(throws: Reason.cloudChanged) { try await app[engine].start(plan) }
        #expect(await app[engine].unsettledSessions().isEmpty)
        #expect(try await bench.save(in: app) == "day1")
    }

    @Test(arguments: Engine.allCases) func aModTheEngineCantTakeIsNamed(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        let files = bench.root.appendingPathComponent("mod/romfs", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        var plan = try bench[engine].plan("frame exit:0")
        plan.overlays = [LaunchOverlay(entry: "mod", role: .gameFiles, location: files)]
        let session = try await app[engine].start(plan)
        let takes = await app[engine].capabilities(of: bench[engine].build, on: Bench.mac).contains(.resourceMods)
        #expect(await session.modsNotStarted() == (takes ? [] : ["mod"]))
        for await _ in session.events() {}
    }

    @Test(arguments: Engine.forSwitch) func theFirstOfTwoModsWinsAndOneTurnedOffIsGone(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        guard await app[engine].capabilities(of: bench[engine].build, on: Bench.mac).contains(.resourceMods) else { return }
        let mods = try ["first", "second"].map { name in
            let files = bench.root.appendingPathComponent("mods/\(name)/romfs", isDirectory: true)
            try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
            try Data(name.utf8).write(to: files.appendingPathComponent("shared.txt"))
            return LaunchOverlay(entry: WorkshopEntryID(name), role: .gameFiles, location: files)
        }
        for (on, found) in [(mods, "first"), ([mods[1]], "second"), ([], nil)] as [([LaunchOverlay], String?)] {
            var plan = try bench[engine].plan("frame mod exit:0")
            plan.overlays = on
            #expect(try await bench[engine].play(plan, on: app[engine]).outcome == .exited)
            #expect(bench[engine].read("mod").flatMap { $0.isEmpty ? nil : $0 } == found)
        }
    }

    @Test(arguments: Engine.forSwitch) func aCheatIsOnFromTheStartOrTurnedOnWhilePlaying(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        guard await app[engine].capabilities(of: bench[engine].build, on: Bench.mac).contains(.cheats) else { return }
        let folder = bench.root.appendingPathComponent("cheats", isDirectory: true), on = folder.appendingPathComponent("LANTERN-1.enabled")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("[Rich]\n04000000 00000001 00000002\n\n[Fast]\n04000000 00000003 00000004\n".utf8).write(to: folder.appendingPathComponent("LANTERN-1.txt"))
        try Data("Rich\n".utf8).write(to: on)
        var plan = try bench[engine].plan("cheats frame cheat:Fast exit:0")
        plan.overlays = [LaunchOverlay(entry: "cheats", role: .cheats, location: folder)]
        _ = try await bench[engine].play(plan, on: app[engine]) { event, _ in
            if event.isPlayable { try Data("Rich\nFast\n".utf8).write(to: on, options: .atomic) }
        }
        #expect(bench[engine].read("cheats") == "Rich\n")
        #expect(bench[engine].read("turned") == "Fast\n")

        _ = try await bench[engine].play(bench[engine].plan("cheats frame exit:0"), on: app[engine])
        #expect(bench[engine].read("cheats") == "")
    }

    @Test(arguments: Engine.allCases) func anEngineWithoutRoomsNeverPlaysOneAlone(_ engine: Engine) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        guard await !app[engine].capabilities(of: bench[engine].build, on: Bench.mac).contains(.localWireless) else { return }
        let seat = Seat(number: 1, person: "host", device: "d1", userSlot: .primary, account: "00000000000000a1", name: "Ana")
        var plan = try bench[engine].plan("frame exit:0")
        plan.online = OnlineParameters(seat: 1, seats: SeatTable(room: "room", version: 1, seats: [seat]), services: [.nex], lan: LANPlan(address: LANAddress(10, 13, 0, 1), prefixLength: 16, server: nil, natCheck: []))
        await #expect(throws: Reason.unsupported.with(["online": "room"])) { try await app[engine].start(plan) }
    }
}
