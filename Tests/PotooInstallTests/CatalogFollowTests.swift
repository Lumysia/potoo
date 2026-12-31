import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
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
        try await rig.decided { try await rig.host.publish(to: [Rig.person]) }
        #expect(await rig.state().update != nil)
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
        try await rig.decided { try await rig.host.publish(to: [Rig.person]) }
        #expect(await rig.state().current?.request == second)
        #expect(await rig.state().preparation == nil)
        await rig.finish()
    }

    @Test("a first download moved to another engine version goes on after a restart, and fetches only what the new build changed")
    func anotherEngineIsPickedDuringTheFirstDownload() async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.fetch, after: 2)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.fetch) }
        let begun = await rig.client.fetched
        let finished = rig.chunkFiles()
        #expect(begun.count == 3 && finished.count == 2)
        let folder = rig.storage.folder(.installs).appending(path: "partial").appending(path: InstallFolder.fileName(begun[2].rawValue))
        try Data("half".utf8).write(to: folder.appending(path: "received"))

        await rig.host.hold(true)
        await rig.host.moveEngine(to: "engine-2", remaking: [.code], withdrawingOthers: true)
        try await rig.host.publish(to: [Rig.person])
        var choice = Rig.choice()
        choice.engine = EnginePick(engine: "fake", commit: "engine-2")
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await eventually { await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 2 }
        await rig.client.gate.release(.fetch)

        let reopened = try await rig.reopened(client: rig.client)
        #expect(rig.chunkFiles() == finished)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "received").path))

        try await rig.host.release()
        try await eventually { await reopened.state(of: rig.title).current != nil }
        let build = try #require(await reopened.state(of: rig.title).current)
        #expect(build.artifact.engineCommit == "engine-2")
        let needed = Set(build.artifact.chunks(for: rig.device).map(\.digest))
        let kept = begun.prefix(2).filter(needed.contains)
        #expect(!kept.isEmpty)
        #expect(await rig.client.fetched.dropFirst(3).allSatisfy { !kept.contains($0) })
        #expect(begun.contains { !needed.contains($0) })
        for digest in begun where !needed.contains(digest) {
            #expect(!rig.chunkFiles().contains(InstallFolder.fileName(digest.rawValue)))
        }
        await rig.finish()
    }

    @Test("a first download goes on with the version it began with, whether or not the host still offers it", arguments: [false, true])
    func engineMovesDuringTheFirstDownload(isWithdrawn: Bool) async throws {
        let rig = try await Rig.make()
        await rig.client.gate.trap(.fetch, after: 2)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.fetch) }

        await rig.host.moveEngine(to: "engine-2", remaking: [.code], withdrawingOthers: isWithdrawn)
        try await rig.decided { try await rig.host.publish(to: [Rig.person]) }
        await rig.client.gate.release(.fetch)
        try await eventually { await rig.state().current != nil }
        #expect(await rig.state().current?.artifact.engineCommit == "0123abcd")
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 1)
        try await eventually { await rig.state().update != nil }
        await rig.finish()
    }

    @Test("a running build is finished with the version it began with after the host stops offering that one")
    func engineIsWithdrawnDuringTheBuild() async throws {
        let rig = try await Rig.make()
        await rig.host.hold(true)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.world.messages(BuildAccepted.self, for: Rig.person).count == 1 }

        await rig.host.moveEngine(to: "engine-2", withdrawingOthers: true)
        try await rig.decided { try await rig.host.publish(to: [Rig.person]) }
        try await rig.host.release()
        try await eventually { await rig.state().current != nil }
        #expect(await rig.state().current?.artifact.engineCommit == "0123abcd")
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 1)
        #expect(await rig.world.messages(BuildCancel.self, for: rig.host.id).isEmpty)
        await rig.finish()
    }

    @Test("a request the host refuses for its version is asked again with the one it offers")
    func refusedVersionIsAskedAgain() async throws {
        let rig = try await Rig.make()
        await rig.host.moveEngine(to: "engine-2", withdrawingOthers: true)
        await rig.host.fail(at: "shaders", .engineVersionNotOffered)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { if case .failed = await rig.state().preparation { true } else { false } }
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().current != nil }
        #expect(await rig.state().current?.artifact.engineCommit == "engine-2")
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 2)
        await rig.finish()
    }

    @Test("a player who picks a version and updates gets it, and the host's newer ones no longer offer an update")
    func pickingAnEngineVersion() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        await rig.host.moveEngine(to: "engine-2")
        await rig.host.moveEngine(to: "engine-3")
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().update != nil }

        var choice = Rig.choice()
        choice.engine = EnginePick(engine: "fake", commit: "engine-2")
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.settled(after: first.request) }
        #expect(await rig.state().current?.artifact.engineCommit == "engine-2")
        #expect(await rig.state().update == nil)

        await rig.host.moveEngine(to: "engine-4", withdrawingOthers: true)
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().update != nil }
        #expect(await rig.state().current?.artifact.engineCommit == "engine-2")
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
        try await rig.decided { try await rig.library.choose(choice) }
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
        try await rig.decided { try await rig.library.choose(choice) }
        #expect(await rig.state().current?.request == first.request)
        #expect(await rig.state().preparation == nil)
        #expect(await rig.host.buildsRun == builds)
        await rig.finish()
    }

    @Test("a choice made before its host's catalog arrived is offered as an update once the catalog does")
    func choiceWaitsForTheCatalog() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)

        await rig.client.hideCatalogs(true)
        try await rig.decided { try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update)) }
        #expect(await rig.state().current?.request == first.request)

        await rig.client.hideCatalogs(false)
        try await rig.host.publish(to: [Rig.person])
        try await eventually { await rig.state().update != nil }
        #expect(await rig.state().current?.request == first.request)
        try await rig.installer.prepare(rig.title, on: nil)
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
        try await eventually { await rig.state().update == GameUpdate(changes: [.engine], engine: "Fake engine engine-3") }
        await rig.finish()
    }

    @Test("moving the game to another host that offers it is an update there that keeps the old build until the new one has started")
    func movingToAnotherHost() async throws {
        var catalog = FakeSamples.catalog()
        catalog.engines[0].versions = [EngineVersion(name: "b", commit: "engine-b")]
        catalog.engines[0].current = "engine-b"
        let world = FakeWorld()
        let other = FakeBuildHost(id: "other-host", name: "Other", world: world, catalog: catalog)
        let rig = try await Rig.make(world: world, otherHosts: [other])
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)

        var choice = Rig.choice()
        choice.host = "other-host"
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.library.choose(choice)
        try await eventually { await rig.state().update != nil }
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.settled(after: first.request) }
        let state = await rig.state()
        #expect(state.current?.artifact.engineCommit == "engine-b")
        #expect(state.fallback?.request == first.request && state.awaitingFirstLaunch)
        await rig.finish()
    }

    @Test("another version chosen for an installed game is an update until the player takes it, and choosing back clears it")
    func choosingWaitsForUpdate() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let requests = await rig.world.messages(BuildRequest.self, for: rig.host.id).count
        #expect(await rig.state().update == nil)

        var choice = Rig.choice(update: Rig.game.versions[1].update)
        choice.chosen = Date(timeIntervalSince1970: 2_000)
        try await rig.decided { try await rig.library.choose(choice) }
        #expect(await rig.state().update != nil)
        #expect(await rig.state().preparation == nil)
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == requests)

        try await rig.decided { try await rig.library.choose(Rig.choice()) }
        #expect(await rig.state().update == nil)

        try await rig.library.choose(choice)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.settled(after: first.request) }
        let state = await rig.state()
        #expect(state.update == nil)
        #expect(state.fallback?.request == first.request)
        await rig.finish()
    }
}
