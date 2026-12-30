import EngineStandIns
import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooSaveSync
import PotooTestSupport
import Testing

/// How a game's saves reach the person's other devices, whichever engine plays it there.
@Suite(.serialized, .timeLimit(.minutes(2))) struct CloudBehaviourTests {
    private let mine = SavePart.player(.primary)

    @Test(arguments: Engine.allCases, Engine.allCases) func aSaveOfARunningGameIsPlayedOnOnAnotherDevice(_ first: Engine, _ second: Engine) async throws {
        let mac = try Bench(), other = try Bench(), cloud = try Cloud(), app = mac.app(), there = other.app()
        defer { mac.remove(); other.remove(); cloud.remove() }
        _ = try await mac[first].play(cloud.plan("frame save:day2 wait", on: first, of: mac), on: app[first]) { event, session in
            guard event.commit != nil else { return }
            try await eventually { try await cloud.save() == "day2" }
            try await session.send(.stop)
        }
        _ = try await other[second].play(cloud.plan("frame save:day3 exit:0", on: second, of: other, taking: .cloud, in: there), on: there[second])
        #expect(other[second].read("loaded") == "day2")
        #expect(try await cloud.save() == "day3")
    }

    @Test(arguments: Engine.allCases) func aGameGoesOnSendingAfterTheAppIsGone(_ engine: Engine) async throws {
        let mac = try Bench(), other = try Bench(), cloud = try Cloud()
        defer { mac.remove(); other.remove(); cloud.remove() }
        var app: Bench.App? = mac.app()
        let started = try await app?[engine].start(cloud.plan("frame save:day2 go:next save:day3 go:last save:day4 exit:0", on: engine, of: mac))
        for await event in try #require(started).events() where event.commit != nil { break }
        weak let gone: AnyObject? = app?[engine] as AnyObject?
        app = nil
        try await eventually { gone == nil }
        mac[engine].go()
        try await eventually { try await cloud.save() == "day3" }
        mac[engine].go("last")
        try await eventually { try await cloud.save() == "day4" }

        let there = other.app()
        _ = try await other[engine].play(cloud.plan("frame exit:0", on: engine, of: other, taking: .cloud, in: there), on: there[engine])
        #expect(other[engine].read("loaded") == "day4")

        let again = mac.app()
        try await eventually { await again[engine].runningSessions().isEmpty }
        #expect(await again[engine].unsettledSessions().first?.commits.map(\.number) == [1, 2, 3])
        #expect(try await mac.save(in: again) == "day4")
    }

    @Test(arguments: Engine.allCases) func aGameWhoseKeeperDiedStillHasItsSavesKept(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        let plan = try await cloud.plan("frame save:day2 go:next save:day3 exit:0", on: engine, of: bench)
        let events = try await bench[engine].play(plan, on: app[engine]) { event, _ in
            guard event.commit?.number == 1 else { return }
            try await eventually { try await cloud.save() == "day2" }
            kill(try #require(try bench.keeper(of: plan.id, on: engine)), SIGKILL)
            bench[engine].go()
        }
        #expect(events.commits.map(\.number) == [1, 2])
        #expect(try await bench.save(in: app) == "day3")
        #expect(try await app.store.sendSave(of: Bench.title, part: mine, cloud: cloud.place, over: nil))
        #expect(try await cloud.save() == "day3")
    }

    @Test(arguments: Engine.allCases) func aCloudSaveMadeMeanwhileIsNotReplaced(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        _ = try await bench[engine].play(cloud.plan("frame save:day2 go:next save:day3 exit:0", on: engine, of: bench), on: app[engine]) { event, _ in
            guard event.commit?.number == 1 else { return }
            try await eventually { try await cloud.save() == "day2" }
            try await cloud.put("elsewhere")
            bench[engine].go()
        }
        #expect(try await cloud.save() == "elsewhere")
        #expect(try await bench.save(in: app) == "day3")
    }

    @Test(arguments: Engine.allCases) func playOfflineStaysHere(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        try await cloud.put("elsewhere")
        try await bench.put("day1", in: app)
        _ = try await bench[engine].play(cloud.plan("frame save:day2 exit:0", on: engine, of: bench, taking: .offline, in: app), on: app[engine])
        #expect(try await cloud.save() == "elsewhere")
        #expect(try await bench.save(in: app) == "day2")
    }

    @Test(arguments: Engine.allCases) func theSaveChosenHereReplacesTheCloudsOnceTheGameShows(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        try await cloud.put("elsewhere")
        try await bench.put("day1", in: app)
        _ = try await bench[engine].play(cloud.plan("exit:3", on: engine, of: bench, taking: .local, in: app), on: app[engine])
        #expect(try await cloud.save() == "elsewhere", "a game that never shows changes nothing")
        _ = try await bench[engine].play(cloud.plan("frame wait", on: engine, of: bench, taking: .local, in: app), on: app[engine]) { event, session in
            guard event.isPlayable else { return }
            try await eventually { try await cloud.save() == "day1" }
            try await session.send(.stop)
        }
    }

    @Test(arguments: Engine.allCases) func aSaveBothSidesHaveIsPlayedOn(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        try await cloud.put("day1")
        try await bench.put("day1", in: app)
        _ = try await bench[engine].play(cloud.plan("frame save:day2 exit:0", on: engine, of: bench), on: app[engine])
        #expect(try await cloud.save() == "day2")
    }

    @Test(arguments: Engine.withDeviceSaves) func thePlayersAndTheDevicesSavesGoToTheirOwnPlaces(_ engine: Engine) async throws {
        let bench = try Bench(keeping: [.player, .device]), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        _ = try await bench[engine].play(cloud.plan("frame save:moved device:grown exit:0", on: engine, of: bench), on: app[engine])
        #expect(try await cloud.save() == "moved")
        #expect(try await cloud.save(.device) == "grown")
    }

    @Test(arguments: Engine.withDeviceSaves) func savesKeptInTwoPlacesNeverMeet(_ engine: Engine) async throws {
        let bench = try Bench(keeping: [.player, .device]), cloud = try Cloud(), other = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove(); other.remove() }
        _ = try await bench[engine].play(plan("frame save:moved device:grown exit:0", keeping: mine, in: cloud, .device, in: other, on: engine, of: bench), on: app[engine])
        #expect(try await cloud.save() == "moved")
        #expect(try await other.save(.device) == "grown")
        #expect(try await cloud.save(.device) == nil)
        #expect(try await other.save() == nil)
        #expect(try cloud.owners() == [LineageFile.name(of: .person("ana"))])
        #expect(try other.owners() == [LineageFile.name(of: .device(of: "ana"))])
    }

    @Test(arguments: Engine.withDeviceSaves) func aPlaceOutOfReachHoldsBackNoOtherPlacesHistory(_ engine: Engine) async throws {
        let bench = try Bench(keeping: [.player, .device]), cloud = try Cloud(), other = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove(); other.remove() }
        let plan = try plan("frame go:first save:moved device:grown exit:0", keeping: mine, in: cloud, .device, in: other, on: engine, of: bench)
        _ = try await bench[engine].play(plan, on: app[engine]) { event, _ in
            guard event.isPlayable else { return }
            try cloud.goAway()
            bench[engine].go("first")
        }
        #expect(try await other.save(.device) == "grown")
        #expect(try other.owners() == [LineageFile.name(of: .device(of: "ana"))])
    }

    @Test(arguments: Engine.allCases) func aSaveIsNotSentBeforeItsHistory(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        let history = cloud.folder.appendingPathComponent(LineageFile.folderName)
        try Data().write(to: history)
        func play(_ steps: String) async throws {
            let plan = try bench[engine].plan(steps, saves: SavePlan(starts: [:], cloud: cloud.place, history: SaveHistoryStart(device: "mac", peer: nil, entries: [:])))
            _ = try await bench[engine].play(plan, on: app[engine])
        }
        try await play("frame save:day2 exit:0")
        #expect(try await cloud.save() == nil)
        try FileManager.default.removeItem(at: history)
        try await play("frame save:day3 exit:0")
        #expect(try await cloud.save() == "day3")
        #expect(try cloud.owners() == [LineageFile.name(of: .person("ana"))])
    }

    @Test(arguments: Engine.allCases) func aCloudSaveThatBreaksDuringASessionIsLeftForThePlayer(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        let half = Data([0xFF, 0xFE])
        _ = try await bench[engine].play(cloud.plan("frame save:day2 go:next save:day3 exit:0", on: engine, of: bench), on: app[engine]) { event, _ in
            guard event.commit?.number == 1 else { return }
            try await eventually { try await cloud.save() == "day2" }
            try half.write(to: cloud.saveFile())
            bench[engine].go()
        }
        #expect(try Data(contentsOf: cloud.saveFile()) == half)
        #expect(try await bench.save(in: app) == "day3")

        let damage = try #require(try await app.store.saveReport(of: Bench.title, part: mine, cloud: cloud.place).cloudDamage)
        func play(agreeing agreed: Digest?) async throws {
            let saves = SavePlan(starts: [mine: SaveStart(choice: .local, cloudDamage: agreed)], cloud: cloud.place)
            _ = try await bench[engine].play(bench[engine].plan("frame exit:0", saves: saves), on: app[engine])
        }
        await #expect(throws: Reason.cloudChanged) { try await play(agreeing: nil) }
        await #expect(throws: Reason.cloudChanged) { try await play(agreeing: "another half") }
        try await play(agreeing: damage)
        #expect(try await cloud.save() == "day3")
    }

    private func plan(_ steps: String, keeping first: SavePart, in cloud: Cloud, _ second: SavePart, in other: Cloud, on engine: Engine, of bench: Bench) throws -> SessionPlan {
        let place = SaveCloudPlace(saves: [first: try #require(cloud.place.saves[first]), second: try #require(other.place.saves[second])])
        return try bench[engine].plan(steps, saves: SavePlan(starts: [:], cloud: place, history: SaveHistoryStart(device: "mac", peer: nil, entries: [:])))
    }

    @Test(arguments: Engine.withDeviceSaves) func aDeviceSaveNobodyOwnsStaysHere(_ engine: Engine) async throws {
        let bench = try Bench(keeping: [.device]), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        let unowned = SaveCloudPlace(folder: cloud.folder, people: cloud.place.people, device: nil)
        _ = try await bench[engine].play(bench[engine].plan("frame save:house exit:0", saves: SavePlan(starts: [:], cloud: unowned)), on: app[engine])
        #expect(try await bench.save(.device, in: app) == "house")
        #expect(try FileManager.default.contentsOfDirectory(atPath: cloud.folder.path).isEmpty)
    }

    @Test(arguments: Engine.allCases) func whatCouldNotBeSentIsTriedAgainWhileTheGameRuns(_ engine: Engine) async throws {
        let bench = try Bench(), cloud = try Cloud(), app = bench.app()
        defer { bench.remove(); cloud.remove() }
        try await playThroughAnOutage(of: cloud, on: engine, of: bench, in: app) {
            try await eventually { try await cloud.save() == "day2" }
        }
    }

    @Test(arguments: Engine.allCases) func whatCouldNotBeSentGoesOutWhenTheGameEnds(_ engine: Engine) async throws {
        var pace = NxnativeStandIn.pace
        pace.beat = 3600
        let bench = try Bench(), cloud = try Cloud(), app = bench.app(pace: pace)
        defer { bench.remove(); cloud.remove() }
        try await playThroughAnOutage(of: cloud, on: engine, of: bench, in: app) { () async throws in
            #expect(try await cloud.save() == nil)
        }
        #expect(try await cloud.save() == "day2")
    }

    private func playThroughAnOutage(of cloud: Cloud, on engine: Engine, of bench: Bench, in app: Bench.App, afterwards: () async throws -> Void) async throws {
        _ = try await bench[engine].play(cloud.plan("frame go:first save:day2 go:next exit:0", on: engine, of: bench), on: app[engine]) { event, _ in
            if event.isPlayable {
                try cloud.goAway()
                bench[engine].go("first")
            } else if event.commit != nil {
                try await eventually { bench.hasFailedToSend(engine) }
                try cloud.comeBack()
                try await afterwards()
                bench[engine].go()
            }
        }
    }
}
