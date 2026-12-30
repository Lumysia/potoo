import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ThisMacHostModelTests {
    @Test func pipelineArchivesAreOffUntilThePersonTurnsThemOn() async {
        let model = ThisMacHostModel(host: FakeThisMacHost())
        await model.reload()
        #expect(model.makesPipelineArchives == false)

        await model.setMakesPipelineArchives(true)
        #expect(model.makesPipelineArchives)
        await model.setMakesPipelineArchives(false)
        #expect(model.makesPipelineArchives == false)
        #expect(model.failure == nil)
    }

    @Test func enginesAreLookedForDailyUntilThePersonChoosesAndWheneverTheyAsk() async {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        await model.reload()
        #expect(model.engineUpdates == .daily && model.engineCheck.last == nil)
        await model.setEngineUpdates(.manually)
        #expect(model.engineUpdates == .manually)
        await model.checkEngines()
        #expect(model.engineCheck.last != nil && model.failure == nil)
        await host.refuse(with: .offline)
        await model.setEngineUpdates(.weekly)
        #expect(model.engineUpdates == .manually && model.failure == .offline)
    }

    @Test func foldersAreKeptWhileTheHostIsOffAndBuildsGoToTheDefaultUntilChosen() async {
        let model = ThisMacHostModel(host: FakeThisMacHost())
        let games = URL(fileURLWithPath: "/Volumes/Disk/Games", isDirectory: true)
        await model.addGameFolders([games, games.appendingPathComponent("Puzzle", isDirectory: true)])
        #expect(model.isOn == false)
        #expect(model.folders?.games.map(\.folder.path) == ["/Volumes/Disk/Games"])
        #expect(model.folders?.outputIsDefault == true)

        let builds = URL(fileURLWithPath: "/Volumes/Disk/Builds", isDirectory: true)
        await model.setOutput(builds)
        #expect(model.folders?.output == builds)
        await model.setOutput(nil)
        #expect(model.folders?.outputIsDefault == true)
        await model.removeGameFolder(games)
        #expect(model.folders?.games.isEmpty == true)
    }

    @Test func aHostThatCannotBuildStaysOnAndSaysWhy() async throws {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        await model.turnOn()
        #expect(model.problem == nil)
        await host.report(problem: Reason.engineVersionMissing.with(["commit": "0123456"]))
        await model.reload()
        #expect(model.isOn)
        #expect(model.problem?.code == Reason.engineVersionMissing.code)
        await model.turnOff()
        #expect(model.problem == nil)
    }

    @Test func thePageFollowsWhatTheHostFinds() async throws {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        let games = URL(fileURLWithPath: "/Volumes/Disk/Games", isDirectory: true)
        await model.addGameFolders([games])
        let following = Task { await model.follow() }
        defer { following.cancel() }
        await host.find(GameFolderReport(path: games.path, files: 5, games: 2))
        try await eventually { model.folders?.games.first?.found?.games == 2 }
        #expect(model.folders?.games.first?.found == GameFolderReport(path: games.path, files: 5, games: 2))
    }
}

extension ThisMacHostModelTests {
    @Test func theOwnerAnswersPeopleWhoAskToUseTheHost() async {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        await host.ask(HostPerson(id: "guest", name: "Guest", isAllowed: false))
        await model.reload()
        #expect(model.people.isEmpty)

        await model.turnOn()
        #expect(model.people == [HostPerson(id: "guest", name: "Guest", isAllowed: false)])
        await model.answer(model.people[0], allow: true)
        #expect(model.people == [HostPerson(id: "guest", name: "Guest", isAllowed: true)])
        await model.answer(model.people[0], allow: false)
        #expect(model.people.isEmpty)

        await host.ask(HostPerson(id: "stranger", name: "Stranger", isAllowed: false))
        await model.reload()
        await model.answer(model.people[0], allow: false)
        #expect(model.people.isEmpty)
        #expect(model.failure == nil)
    }
}

extension ThisMacHostModelTests {
    @Test func theWindowShowsWhatTheHostDoesAndSendsItsOwnersOrders() async {
        let host = FakeThisMacHost()
        let model = BuildHostActivityModel(host: host)
        let now = Date()
        let running = HostJob(id: "one", kind: .game, state: .running, title: TitleID("lantern"), name: "Lantern Valley", platform: .iOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), askedBy: ["Mika"], created: now, progress: BuildProgress(job: "one", requests: [], step: BuildStep(name: "compile", reused: false), stepIndex: 1, stepCount: 2, elapsed: .seconds(3)))
        let failed = HostJob(id: "two", kind: .game, state: .failed, title: TitleID("harbor"), name: "Harbor Racers", platform: .macOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), created: now, finished: now, failedStep: "compile", logTail: ["boom"])
        let kept = StoredBuild(id: "sha256:kept", title: TitleID("lantern"), name: "Lantern Valley", platform: .macOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), bytes: 2_000_000, finished: now, lastUsed: now)
        await host.report(HostActivity(jobs: [running, failed], builds: [kept], engines: [], storedBytes: 2_000_000))
        await model.reload()
        #expect(model.isOn == false)
        #expect(model.jobs.isEmpty)

        try? await host.turnOn()
        await model.reload()
        #expect(model.open.map(\.id) == ["one"])
        #expect(model.recent.map(\.id) == ["two"])
        #expect(model.storedBytes == 2_000_000)

        await model.cancel(running)
        #expect(model.open.isEmpty)
        await model.buildAgain(failed)
        #expect(model.open.map(\.name) == ["Harbor Racers"])
        await model.delete(kept)
        #expect(model.builds.isEmpty)
        #expect(model.failure == nil)
    }
}

extension ThisMacHostModelTests {
    @Test func eachEngineIsOffOrOnOneOfItsVersions() async throws {
        let host = FakeThisMacHost()
        let old = EngineVersion(name: "1.0+potoo.1", commit: "c1"), new = EngineVersion(name: "1.0+potoo.2", commit: "c2")
        await host.report([HostEngine(traits: FakeSamples.engine, versions: [old, new], current: "c1")])
        let model = ThisMacHostModel(host: host)
        await model.reload()
        let engine = try #require(model.engines.first)
        #expect(engine.setting == .newest && engine.chosen == new && engine.current == old && engine.isBehind)
        #expect(engine.options == [EngineOption(name: new.name, choice: .newest, tag: .newest), EngineOption(name: old.name, choice: .version(commit: "c1"))])
        #expect(engine.selection == .newest)

        await model.set("fake", to: .version(commit: "c1"))
        #expect(model.engines.first?.chosen == old && model.engines.first?.isBehind == false)
        #expect(model.engines.first?.selection == .version(commit: "c1"))

        await model.set("fake", to: .off)
        #expect(model.engines.first?.selection == .off)
        #expect(model.engines.first?.chosen == nil && model.engines.first?.current == nil && model.engines.first?.isBehind == false)
        #expect(model.failure == nil)
    }

    @Test func theServiceSaysSinceWhenItRunsAndWhatItBuilds() async throws {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        await model.reload()
        #expect(model.started == nil)

        await model.turnOn()
        let started = try #require(model.started)
        let created = Date()
        await host.report(HostActivity(jobs: [
            HostJob(id: "a", kind: .game, state: .running, title: TitleID("lantern"), name: "Lantern", platform: .macOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), created: created),
            HostJob(id: "b", kind: .game, state: .queued, title: TitleID("harbor"), name: "Harbor", platform: .iOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), created: created),
            HostJob(id: "c", kind: .game, state: .built, title: TitleID("meadow"), name: "Meadow", platform: .iOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), created: created),
        ]))
        await model.reload()
        #expect(model.building?.name == "Lantern")
        #expect(model.waiting == 1)
        #expect(model.unfinished.map(\.id) == ["a", "b"])

        await model.restart()
        #expect(await host.restarts == 1)
        #expect(model.isOn)
        #expect(try #require(model.started) >= started)

        await model.turnOff()
        #expect(model.started == nil)
        #expect(model.unfinished.isEmpty)
    }
}
