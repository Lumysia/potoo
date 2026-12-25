import Foundation
import PotooBuildHost
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct EngineVersionTests {
    private let old = EngineVersion(name: "1.0+potoo.1", commit: "0ld0001")
    private let now = EngineVersion(name: "1.0+potoo.2", commit: "abc1234")
    private let next = EngineVersion(name: "1.0+potoo.3", commit: "new0003")

    private func commits(_ host: BuildService) async -> [[String]] { await host.offers().map { $0.versions.map(\.commit) } }

    @Test func aNewVersionIsOfferedOnceItIsHereAndTheHostGoesOnUntilThen() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let engine = fixture.engine
        #expect(await fixture.host.use([EngineSetup(builder: engine, versions: [now, next])]))
        #expect(await fixture.host.offers().map(\.current) == ["abc1234"])
        #expect(await commits(fixture.host) == [["abc1234"]])
        #expect(await fixture.host.use([EngineSetup(builder: engine, versions: [now, next])]) == false)

        engine.setUnreachable(["new0003"])
        await #expect(throws: Reason.engineVersionMissing.with(["commit": "new0003"])) { try await fixture.host.fetchEngines() }
        #expect(await fixture.host.hostEngines().first?.problem == Reason.engineVersionMissing.with(["commit": "new0003"]))
        #expect(await fixture.host.offers().map(\.current) == ["abc1234"])

        engine.setUnreachable([])
        try await fixture.host.fetchEngines()
        #expect(await fixture.host.hostEngines().first?.problem == nil)
        #expect(await fixture.host.offers().map(\.current) == ["new0003"])
        #expect(await commits(fixture.host) == [["abc1234", "new0003"]])
    }

    @Test func anEngineThatIsOffFetchesNothingUntilItIsTurnedOnAndHasWhatItNeeds() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let host = fixture.host
        func setup(_ setting: EngineSwitch, missing: Reason? = nil) -> [EngineSetup] {
            [EngineSetup(builder: fixture.engine, versions: [next], setting: setting, missing: missing)]
        }
        _ = await host.use(setup(.off, missing: .consoleKeysNeeded))
        try await host.fetchEngines()
        #expect(await host.hostEngines().map(\.problem) == [nil])

        #expect(await host.use(setup(.newest, missing: .consoleKeysNeeded)))
        try await host.fetchEngines()
        #expect(await host.hostEngines().map(\.problem) == [.consoleKeysNeeded])
        #expect(await host.offers().isEmpty)
        #expect(fixture.engine.prepared == [])

        #expect(await host.use(setup(.off)))
        #expect(await host.use(setup(.newest)))
        #expect(await host.hostEngines().map(\.problem) == [nil])
        try await host.fetchEngines()
        #expect(await host.offers().map(\.current) == ["new0003"])

        #expect(await host.use(setup(.off)))
        #expect(await host.offers().isEmpty)
    }

    @Test func theOwnersVersionIsFetchedFirstAndKeptWhenANewerOneIsAdded() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let chosen = EngineSwitch.version(commit: old.commit)
        _ = await fixture.host.use([EngineSetup(builder: fixture.engine, versions: [old, now, next], setting: chosen)])
        try await fixture.host.fetchEngines()
        #expect(fixture.engine.prepared == ["0ld0001", "new0003"])
        #expect(await fixture.host.offers().map(\.current) == ["0ld0001"])
    }

    @Test func changingTheVersionLeavesARunningBuildAlone() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0")
        fixture.engine.setReady(["abc1234", "new0003"])
        fixture.engine.hold()
        let request = fixture.request(fixture.manifest(base: base))
        try await fixture.host.receive(request, from: "friend")
        while !fixture.engine.isHeld { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await fixture.host.use([EngineSetup(builder: fixture.engine, versions: [next])]))
        #expect(await fixture.host.offers().map(\.current) == ["new0003"])
        try await fixture.host.checkOffered(request.manifest)
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.map(\.manifest.engineCommit) == ["abc1234"])
        guard case .built = try #require(fixture.transport.messages(BuildFinished.self).last).result else { Issue.record("not built"); return }

        try await fixture.host.checkOffered(request.manifest)
        await #expect(throws: Reason.engineVersionNotOffered.with(["engine": "test-engine", "commit": "0ld0001"])) {
            try await fixture.host.checkOffered(fixture.manifest(base: base, engineCommit: "0ld0001"))
        }
    }

    @Test func anEngineThatIsOffOffersNoGames() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0")
        var setup = fixture.setup
        setup.setting = .off
        #expect(await fixture.host.use([setup]))
        let catalog = try await fixture.host.catalog()
        #expect(catalog.engines.isEmpty)
        #expect(catalog.games.flatMap(\.versions).allSatisfy { $0.engines.isEmpty })
        setup.setting = .newest
        #expect(await fixture.host.use([setup]))
        #expect(try await fixture.host.catalog().games.first?.versions.first?.engines == ["test-engine": DeviceClass.allCases])
    }

    @Test func eachEngineBuildsWhatWasAskedOfIt() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let second = TestEngine("second-engine")
        second.setDevices([.mac])
        _ = await fixture.host.use([fixture.setup, EngineSetup(builder: second, versions: [EngineVersion(name: "7", commit: "abc1234")])])
        let base = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0")
        #expect(try await fixture.host.catalog().games.first?.versions.first?.engines == ["test-engine": DeviceClass.allCases, "second-engine": [.mac]])
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, engine: "second-engine")), from: "friend")
        await fixture.host.waitUntilIdle()
        #expect(second.builds.count == 1 && fixture.engine.builds.isEmpty)
    }

    @Test func anEngineForAnotherKindOfComputerIsNeverOffered() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let foreign = TestEngine("foreign", buildsOn: HostSystem.current == .macOS ? [.linux] : [.macOS])
        _ = await fixture.host.use([EngineSetup(builder: foreign, versions: [now])])
        #expect(await fixture.host.offers().isEmpty)
        #expect(await fixture.host.hostEngines().first?.problem == .engineNotForHost)
    }

    @Test func versionsAreNumberedWithinTheirUpstreamVersion() throws {
        var versions: [EngineVersion] = []
        #expect(throws: Reason.malformed.with(["missing": "upstream"])) { try versions.add("c1") }
        #expect(try versions.add("c1", upstream: "1.0").name == "1.0+potoo.1")
        #expect(try versions.add("c2").name == "1.0+potoo.2")
        #expect(try versions.add("c3", upstream: "1.1", isUpstream: true).name == "1.1")
        #expect(try versions.add("c4").name == "1.1+potoo.1")
        #expect(throws: Reason.alreadyRegistered.with(["version": "1.0+potoo.2", "commit": "c2"])) { try versions.add("c2") }
        #expect(versions.map(\.commit) == ["c1", "c2", "c3", "c4"])
    }

    @Test(arguments: [(true, false, ["1.3.1", "1.3.2"]), (false, false, ["1.3.1+potoo.1", "1.3.2+potoo.1"]), (false, true, ["1.3.1", "1.3.2"])])
    func anEngineRunAsUpstreamMadeItKeepsItsNames(isUnmodified: Bool, isUpstream: Bool, names: [String]) throws {
        var setup = EngineSetup(builder: TestEngine(isUnmodified: isUnmodified), versions: [])
        _ = try setup.add("c1", upstream: "1.3.1", isUpstream: isUpstream)
        _ = try setup.add("c2", upstream: "1.3.2", isUpstream: isUpstream)
        #expect(setup.versions.map(\.name) == names)
    }
}
