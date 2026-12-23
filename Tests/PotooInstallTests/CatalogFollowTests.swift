import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooInstall

@Suite(.timeLimit(.minutes(1))) struct CatalogFollowTests {
    @Test("a newer engine in the host's catalog offers an update, and the old build plays until the player takes it")
    func newerEngineOffersAnUpdate() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        #expect(await rig.state().update == nil)
        let builds = await rig.host.buildsRun

        await rig.host.moveEngine(to: "engine-2")
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().update != nil }
        try await Task.sleep(for: .milliseconds(300))
        let offered = await rig.state()
        #expect(offered.current?.request == first.request && offered.preparation == nil)
        #expect(await rig.host.buildsRun == builds)

        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.settled(after: first.request) }
        let state = await rig.state()
        #expect(state.current?.artifact.engineCommit == "engine-2")
        #expect(state.fallback?.request == first.request && state.awaitingFirstLaunch)
        #expect(state.update == nil)

        let second = try #require(state.current?.request)
        try await rig.host.publish(to: [Rig.person])
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.state().current?.request == second)
        #expect(await rig.state().preparation == nil)
        await rig.finish()
    }

    @Test("a play choice that only gains its version number asks the host for nothing")
    func versionNumberNeedsNoBuild() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let builds = await rig.host.buildsRun

        var choice = Rig.choice()
        choice.versionNumber = Rig.game.versions.first?.number
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.state().current?.request == first.request)
        #expect(await rig.state().preparation == nil)
        #expect(await rig.host.buildsRun == builds)
        await rig.finish()
    }

    @Test("turning on a mod that is laid over the game at launch asks the host for nothing")
    func resourceModNeedsNoBuild() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let builds = await rig.host.buildsRun

        var choice = Rig.choice()
        choice.mods = [ModSelection(entry: "night-sky", version: 1, kind: .resourceMod, files: ["sha256:1"])]
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.state().current?.request == first.request)
        #expect(await rig.state().preparation == nil)
        #expect(await rig.host.buildsRun == builds)
        await rig.finish()
    }

    @Test("a choice made before its host's catalog arrived is prepared once the catalog does")
    func choiceWaitsForTheCatalog() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)

        await rig.client.hideCatalogs(true)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.state().current?.request == first.request)

        await rig.client.hideCatalogs(false)
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.settled(after: first.request) }
        #expect(await rig.state().current?.artifact.gameBuild == GameBuildID("build-\(Rig.game.versions[1].update!.rawValue)"))
        await rig.finish()
    }

    @Test("an update says how much it downloads, and whether the shaders are made again", arguments: [
        (Set<ChunkRole>([.code]), GameUpdate.Estimate(download: 2048, remakesShaders: false)),
        (Set<ChunkRole>([.code, .shaderLibrary]), GameUpdate.Estimate(download: 2048 + 1024, remakesShaders: true)),
    ])
    func anUpdateSaysHowBigItIs(remade: Set<ChunkRole>, estimate: GameUpdate.Estimate) async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)

        await rig.host.moveEngine(to: "engine-2", remaking: remade)
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().update != nil }
        #expect(await rig.state().update?.estimate == estimate)

        await rig.host.moveEngine(to: "engine-3")
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().update == GameUpdate() }
        await rig.finish()
    }

    @Test("moving the game to another host that offers it prepares it there and keeps the old build until the new one has started")
    func movingToAnotherHost() async throws {
        var catalog = FakeSamples.catalog()
        catalog.engineCommit = "engine-b"
        let world = FakeWorld()
        let other = FakeBuildHost(id: "other-host", name: "Other", world: world, catalog: catalog)
        let rig = try await Rig.make(world: world, otherHosts: [other])
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)

        var choice = Rig.choice()
        choice.host = "other-host"
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await eventually { await rig.settled(after: first.request) }
        let state = await rig.state()
        #expect(state.current?.artifact.engineCommit == "engine-b")
        #expect(state.fallback?.request == first.request && state.awaitingFirstLaunch)
        await rig.finish()
    }
}
