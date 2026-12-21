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
        #expect(await rig.state().updateAvailable == false)
        let builds = await rig.host.buildsRun

        await rig.host.moveEngine(to: "engine-2")
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().updateAvailable }
        try await Task.sleep(for: .milliseconds(300))
        let offered = await rig.state()
        #expect(offered.current?.request == first.request && offered.preparation == nil)
        #expect(await rig.host.buildsRun == builds)

        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.settled(after: first.request) }
        let state = await rig.state()
        #expect(state.current?.artifact.engineCommit == "engine-2")
        #expect(state.fallback?.request == first.request && state.awaitingFirstLaunch)
        #expect(state.updateAvailable == false)

        let second = try #require(state.current?.request)
        try await rig.host.publish(to: [Rig.person])
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.state().current?.request == second)
        #expect(await rig.state().preparation == nil)
        await rig.finish()
    }

    @Test("a play choice made without its version number gets it from a catalog, and no new build starts for it")
    func versionNumberIsRecordedWithoutABuild() async throws {
        let rig = try await Rig.make()
        #expect(await rig.library.choice(for: rig.title)?.versionNumber == Rig.game.versions.first?.number)
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let builds = await rig.host.buildsRun

        var choice = Rig.choice(update: Rig.game.versions.last?.update)
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await eventually { await rig.settled(after: first.request) }
        let updated = try #require(await rig.state().current?.request)
        #expect(await rig.library.choice(for: rig.title)?.versionNumber == nil)
        let afterUpdate = await rig.host.buildsRun

        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.library.choice(for: rig.title)?.versionNumber == Rig.game.versions.last?.number }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.state().current?.request == updated)
        #expect(await rig.state().preparation == nil)
        #expect(await rig.host.buildsRun == afterUpdate)
        #expect(afterUpdate > builds)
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
