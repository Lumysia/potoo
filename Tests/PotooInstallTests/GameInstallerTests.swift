import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInstall
import PotooInterface
import PotooTestSupport
import Testing

struct GameInstallerTests {
    @Test("a game goes from not prepared to installed and awaiting its first launch")
    func notPreparedToAwaitingFirstLaunch() async throws {
        let rig = try await Rig.make()
        #expect(await rig.state() == InstallState(title: rig.title))
        await rig.client.setFetchDelay(.milliseconds(30))
        let watched = Watched(rig.installer, rig.title)
        let build = try await rig.install()
        let state = await rig.state()
        #expect(state.awaitingFirstLaunch && state.fallback == nil && state.launch == .available)
        #expect(build.files.count == build.artifact.chunks(for: rig.device).count + build.joined.count)
        #expect(build.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(FileManager.default.fileExists(atPath: build.folder.appending(path: "placed").path))
        let phases = await watched.phases()
        #expect(phases.contains { if case .building = $0 { true } else { false } })
        #expect(phases.contains { if case .downloading = $0 { true } else { false } })
        try await eventually {
            let kept = await rig.state().current?.files.count
            return await rig.world.messages(HeldChunks.self, for: rig.host.id).last?.content.chunks.count == kept
        }
        await rig.finish()
    }

    @Test("a code mod the engine can't use stays out of the build and in the choice")
    func aModTheEngineCannotUseIsLeftOut() async throws {
        let rig = try await Rig.make(engineMods: [.resourceMods])
        var choice = Rig.choice()
        choice.mods = [ModSelection(entry: "patch", version: 1, kind: .codePatch, files: [Digest("sha256:patch")])]
        try await rig.library.choose(choice)
        let build = try await rig.install()
        let asked = await rig.world.messages(BuildRequest.self, for: rig.host.id)
        #expect(asked.last?.content.id == build.request)
        #expect(asked.allSatisfy { $0.content.manifest.codeMods.isEmpty })
        #expect(await rig.library.choice(for: rig.title)?.mods == choice.mods)
        await rig.finish()
    }

    @Test("a copy of the app that takes no downloaded code refuses a build with code before fetching anything")
    func codeIsRefusedWhereNoEngineTakesIt() async throws {
        let rig = try await Rig.make(takesDownloadedCode: false)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { if case .failed = await rig.state().preparation { true } else { false } }
        let state = await rig.state()
        #expect(state.preparation == .failed(.noEngineForDevice))
        #expect(state.current == nil)
        let chunks = rig.storage.folder(.installs).appending(path: "chunks").path
        #expect((try? FileManager.default.contentsOfDirectory(atPath: chunks)) ?? [] == [])
        await rig.finish()
    }

    @Test("a file that is code under any of its names counts as code")
    func codeListedUnderASecondRoleIsRefusedToo() async throws {
        let rig = try await Rig.make(takesDownloadedCode: false)
        await rig.host.hold(true)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.world.messages(BuildRequest.self, for: rig.host.id).last != nil }
        let asked = try #require(await rig.world.messages(BuildRequest.self, for: rig.host.id).last)
        let file = await rig.world.put(Data("code".utf8)), manifest = asked.content.manifest
        let chunks = [ChunkRole.dlc, .code].map { Chunk(role: $0, digest: file, size: 4) }
        let artifact = ArtifactManifest(engine: manifest.engine, engineCommit: manifest.engineCommit, title: rig.title, gameBuild: "b1", buildKey: "k", chunks: chunks)
        _ = try await rig.world.send(BuildFinished(request: asked.content.id, result: .built(artifact)), from: rig.host.id, to: [asked.from])
        try await eventually { let state = await rig.state(); return state.current != nil || state.preparation == .failed(.noEngineForDevice) }
        #expect(await rig.state().current == nil)
        await rig.finish()
    }

    @Test("an update keeps the old build until the new one reaches a first frame")
    func updateKeepsOldBuildUntilFirstFrame() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        #expect(await rig.state().awaitingFirstLaunch == false)

        let second = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        var state = await rig.state()
        #expect(state.current?.request == second.request && state.fallback?.request == first.request && state.awaitingFirstLaunch)

        await rig.installer.firstLaunchEnded(rig.title, request: second.request, playable: true)
        state = await rig.state()
        #expect(state.current?.request == second.request && state.fallback == nil && !state.awaitingFirstLaunch)
        let kept = Set(second.artifact.chunks(for: rig.device).map(\.digest))
        #expect(first.artifact.chunks(for: rig.device).filter { !kept.contains($0.digest) }.allSatisfy { !FileManager.default.fileExists(atPath: first.files[$0.digest]!.path) })
        #expect(!FileManager.default.fileExists(atPath: first.folder.path))
        await rig.finish()
    }

    @Test("a new build that fails before its first frame rolls back, and the same choice isn't retried by itself")
    func failedFirstLaunchRollsBack() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let second = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        let builds = await rig.host.buildsRun

        await rig.installer.firstLaunchEnded(rig.title, request: second.request, playable: false)
        let state = await rig.state()
        #expect(state.current?.request == first.request && state.fallback == nil && !state.awaitingFirstLaunch)
        #expect(state.preparation == .failed(.firstLaunchFailed))
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)
        #expect(!FileManager.default.fileExists(atPath: second.folder.path))
        #expect(first.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        let reopened = try await rig.reopened()
        #expect(await reopened.state(of: rig.title).current?.request == first.request)
        #expect(await rig.host.buildsRun == builds)

        try await rig.install(on: reopened)
        #expect(await reopened.state(of: rig.title).preparation == nil)
        await rig.finish()
    }

    @Test("an installed build keeps the version and add-ons its host named, across a restart")
    func installedContents() async throws {
        let rig = try await Rig.make()
        let choice = Rig.choice(update: Rig.game.versions[1].update, dlc: [Rig.game.dlc[0].digest])
        let built = try await rig.choose(choice)
        let expected = BuildContents(update: choice.update, version: Rig.game.versions[1], addOns: [Rig.game.dlc[0]])
        #expect(built.contents == expected)
        let reopened = try await rig.reopened()
        #expect(await reopened.state(of: rig.title).current?.contents == expected)
        await rig.finish()
    }

    @Test("a second update before the first one ever played keeps the last build that did")
    func fallbackIsTheLastProvenBuild() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        _ = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        let third = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update, dlc: [Rig.game.dlc[0].digest]))
        let state = await rig.state()
        #expect(state.current?.request == third.request && state.fallback?.request == first.request)
        try await rig.installer.rollBack(rig.title)
        #expect(await rig.state().current?.request == first.request)
        let chosen = await rig.library.choice(for: rig.title)
        #expect(chosen?.update == nil && chosen?.dlc == [])
        #expect(await rig.state().update == nil)
        await #expect(throws: Reason.noFallback) { try await rig.installer.rollBack(rig.title) }
        await rig.finish()
    }

    @Test("an update fetches only the chunks whose digest changed and reports the rest as reused")
    func updateFetchesOnlyChangedChunks() async throws {
        let rig = try await Rig.make()
        let first = try await rig.joined(try await rig.install())
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let fetchedBefore = await rig.client.fetched.count
        await rig.client.setFetchDelay(.milliseconds(30))
        let watched = Watched(rig.installer, rig.title)
        let second = try await rig.choose(Rig.choice(dlc: [Rig.game.dlc[0].digest]))
        let changed = Set(second.artifact.chunks(for: rig.device).map(\.digest)).subtracting(first.artifact.chunks(for: rig.device).map(\.digest))
        #expect(!changed.isEmpty)
        #expect(Array(await rig.client.fetched.dropFirst(fetchedBefore)).sorted() == changed.sorted())
        let progress = await watched.phases().compactMap { phase -> TransferProgress? in
            if case .downloading(let progress) = phase { progress } else { nil }
        }
        let shared = second.artifact.chunks(for: rig.device).filter { !changed.contains($0.digest) }.reduce(Int64(0)) { $0 + $1.size }
        let changedSize = second.artifact.chunks(for: rig.device).filter { changed.contains($0.digest) }.reduce(Int64(0)) { $0 + $1.size }
        #expect(!progress.isEmpty)
        #expect(progress.allSatisfy { $0.reused == shared && $0.toDownload == changedSize })
        await rig.finish()
    }

    @Test("losing the network mid-download fails the update, keeps the old build, and a retry fetches only what's missing")
    func offlineDuringDownload() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        await rig.client.setOffline(true)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.state().preparation == .failed(.offline) }
        let state = await rig.state()
        #expect(state.current?.request == first.request && state.launch == .available)

        await rig.client.setOffline(false)
        let fetchedBefore = await rig.client.fetched.count
        try await rig.install()
        let second = try #require(await rig.state().current)
        let changed = Set(second.artifact.chunks(for: rig.device).map(\.digest)).subtracting(first.artifact.chunks(for: rig.device).map(\.digest))
        #expect(Set(await rig.client.fetched.dropFirst(fetchedBefore)) == changed)
        #expect(await rig.state().fallback?.request == first.request)
        await rig.finish()
    }

    @Test("a download its host reaches only through a relay waits, says since when, and goes on once the player allows the relay")
    func relayOnlyDownload() async throws {
        let rig = try await Rig.make()
        await rig.client.reachHostsOnlyByRelay(true)
        let installing = Task { try await rig.install() }
        try await eventually {
            guard case .downloading(let transfer) = await rig.state().preparation else { return false }
            return transfer.waiting?.kind == .directPath
        }
        #expect(await rig.state().current == nil)
        await rig.installer.allowRelay(rig.title)
        _ = try await installing.value
        #expect(await rig.state().current != nil)
        await rig.finish()
    }

    @Test("an app killed while the host builds resumes the same request when it opens again")
    func resumesAfterRestart() async throws {
        let rig = try await Rig.make()
        await rig.host.hold(true)
        await rig.client.gate.trap(.updates)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.updates) }

        let reopened = try await rig.reopened()
        await rig.client.gate.release(.updates)
        try await rig.host.release()
        try await eventually { await reopened.state(of: rig.title).current != nil }
        #expect(await reopened.state(of: rig.title).awaitingFirstLaunch)
        #expect(await rig.host.buildsRun == 1)
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 1)
        await rig.finish()
    }

    @Test("cancelling stops the request, leaves the installed build alone, and the choice isn't picked up again by itself")
    func cancel() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        await rig.host.hold(true)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { if case .building = await rig.state().preparation { true } else { false } }
        await rig.installer.cancel(rig.title)
        let state = await rig.state()
        #expect(state.preparation == nil && state.current?.request == first.request && state.launch == .available)
        try await rig.host.release()
        #expect(await rig.host.buildsRun == 1)
        #expect(await rig.state().current?.request == first.request)
        await rig.finish()
    }

    @Test("a build the host holds back says why, and goes on when the host does")
    func pausedOnTheHost() async throws {
        let rig = try await Rig.make()
        await rig.host.hold(true)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.world.messages(BuildAccepted.self, for: Rig.person).count == 1 }
        try await eventually { await rig.state().preparation == .building(.queued(ahead: 0)) }
        try await rig.host.pause(for: .hostPlaying)
        try await eventually { if case .building(.queued(ahead: 0, _), paused: .hostPlaying) = await rig.state().preparation { true } else { false } }
        try await rig.host.pause(for: nil)
        try await eventually { if case .building(_, paused: nil) = await rig.state().preparation { true } else { false } }
        try await rig.host.release()
        try await eventually { await rig.state().current != nil }
        await rig.finish()
    }

    @Test("cancelling a first install means the game isn't wanted here any more")
    func cancelFirstInstall() async throws {
        let rig = try await Rig.make()
        await rig.host.hold(true)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.world.messages(BuildAccepted.self, for: Rig.person).count == 1 }
        await rig.installer.cancel(rig.title)
        #expect(await rig.state() == InstallState(title: rig.title))
        let reopened = try await rig.reopened()
        #expect(await reopened.state(of: rig.title) == InstallState(title: rig.title))
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 1)
        await rig.finish()
    }

    @Test("not enough space refuses the download with sizes, and reclaiming makes room")
    func notEnoughSpace() async throws {
        let rig = try await Rig.make()
        try await rig.install()
        await rig.client.gate.trap(.pipeline)
        let chosen = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        await rig.client.gate.release(.pipeline)
        let second = try await rig.joined(chosen)
        await rig.installer.firstLaunchEnded(rig.title, request: second.request, playable: true)
        #expect(await rig.state().fallback == nil)

        rig.storage.setAvailableBytes(FreeSpace.reserve)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update, dlc: [Rig.game.dlc[0].digest]))
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { if case .failed(let reason) = await rig.state().preparation { reason.code == Reason.notEnoughSpace.code } else { false } }
        guard case .failed(let reason) = await rig.state().preparation else { return }
        #expect(Int64(reason.details["available"] ?? "") == FreeSpace.reserve)
        #expect((Int64(reason.details["needed"] ?? "") ?? 0) > FreeSpace.reserve)
        #expect(await rig.state().current?.request == second.request)
        let installedFiles = await rig.state().current?.files.count
        #expect(rig.chunkFiles().count == installedFiles)

        let reclaimable = await rig.installer.reclaimable()
        #expect(reclaimable.map(\.kind) == [.installed])
        let pending = try #require(await rig.world.messages(BuildFinished.self, for: Rig.person).last.flatMap { message -> ArtifactManifest? in
            if case .built(let artifact) = message.content.result { artifact } else { nil }
        })
        let kept = Set(pending.chunks(for: rig.device).map(\.digest))
        let freed = second.files.filter { !kept.contains($0.key) }
        let onDisk = freed.values.reduce(Int64(0)) { $0 + Int64(((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size]) as? NSNumber)?.int64Value ?? 0) }
        let code = second.artifact.chunks(for: rig.device).filter { $0.role == .code }.reduce(Int64(0)) { $0 + $1.size }
        #expect(reclaimable.first?.bytes == onDisk + code)
        try await rig.installer.reclaim(try #require(reclaimable.first))
        #expect(rig.chunkFiles().count == second.files.count - freed.count, "chunks the waiting update needs stay")
        #expect(await rig.state().current == nil)

        rig.storage.setAvailableBytes(100_000_000_000)
        try await rig.install()
        await rig.finish()
    }

    @Test("files lost while the app was closed (a restore to a new device) are noticed and fetched again")
    func reconcilesMissingFiles() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        let lost = try #require(build.artifact.chunks(for: rig.device).first { $0.role == .gameData })
        try FileManager.default.removeItem(at: build.files[lost.digest]!)
        #expect(await rig.installer.launchAvailability(of: rig.title) == .unavailable(.damagedFile))

        let fetchedBefore = await rig.client.fetched.count
        let reopened = try await rig.reopened(client: rig.client)
        try await eventually { await reopened.launchAvailability(of: rig.title) == .available }
        let refetched = Array(await rig.client.fetched.dropFirst(fetchedBefore))
        #expect(refetched == [lost.digest], "\(refetched) \(lost.digest)")
        #expect(await rig.host.buildsRun == 1)
        await rig.finish()
    }

    @Test("verify fetches a damaged chunk again")
    func verifyRepairs() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        let chunk = try #require(build.artifact.chunks(for: rig.device).first { $0.role == .code })
        let stored = try #require(build.files[chunk.digest])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stored.path)
        try Data("damaged".utf8).write(to: stored)
        try await rig.installer.verify(rig.title)
        #expect(try await rig.client.verify(chunk, of: build.request, at: build.files[chunk.digest]!))
        await rig.finish()
    }

    @Test("every stored chunk is named to the client where it lies, and none once its file is gone")
    func heldChunksAreNamedWhereTheyLie() async throws {
        let rig = try await Rig.make()
        func areNamed() async -> Bool {
            let held = await rig.client.held.values.map(\.standardizedFileURL)
            return Set(held.map(\.lastPathComponent)) == rig.chunkFiles() && held.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
        }
        let first = try await rig.joined(try await rig.install())
        #expect(!rig.chunkFiles().isEmpty)
        try await eventually { await areNamed() }
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let second = try await rig.joined(try await rig.choose(Rig.choice(update: Rig.game.versions[1].update)))
        try await eventually { await areNamed() }
        try await rig.installer.rollBack(rig.title)
        #expect(await rig.state().current?.request == first.request)
        #expect(second.request != first.request)
        try await eventually { await areNamed() }
        try await rig.installer.delete(rig.title)
        try await eventually { rig.chunkFiles().isEmpty }
        try await eventually { await rig.client.held.isEmpty }
        await rig.finish()
    }

    @Test("the runtime's blocker stops the launch with its reason")
    func blockedLaunch() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        await rig.engine.block(build, .needsNewerApp)
        #expect(await rig.installer.launchAvailability(of: rig.title) == .unavailable(.needsNewerApp))
        await rig.engine.block(build, nil)
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)
        await rig.finish()
    }

    @Test("deleting removes the files and withdraws this device's intent")
    func delete() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        try await rig.installer.delete(rig.title)
        #expect(await rig.state() == InstallState(title: rig.title))
        #expect(rig.chunkFiles().isEmpty && !FileManager.default.fileExists(atPath: build.folder.path))
        let reopened = try await rig.reopened()
        #expect(await reopened.state(of: rig.title).current == nil)
        try await eventually { await rig.world.messages(HeldChunks.self, for: rig.host.id).last?.content.chunks.isEmpty == true }
        await rig.finish()
    }

    @Test("another device asks this one to install, then withdraws it")
    @MainActor
    func remoteIntent() async throws {
        let rig = try await Rig.make()
        let data = FakeBurrow(.fresh("Player")).burrow.data
        try await data.register(DataKinds.all)
        await rig.installer.connect(data)
        let intents = LatestRecords<String, InstallIntent>(InstallIntent.self)
        let wanted = InstallIntent(device: rig.device.id, title: rig.title, wanted: true, at: Date())
        try await data.set(wanted, for: wanted.recordKey, in: intents)
        try await eventually { await rig.state().current != nil }
        await rig.engine.setCacheBytes(9_000, of: rig.title)

        let withdrawn = InstallIntent(device: rig.device.id, title: rig.title, wanted: false, at: Date())
        try await data.set(withdrawn, for: withdrawn.recordKey, in: intents)
        try await eventually { await rig.state().current == nil }
        try await eventually { await rig.engine.cacheBytes(of: rig.title) == 0 && rig.chunkFiles().isEmpty }
        await rig.finish()
    }

    @Test("an intent written before Burrow exists is handed over once it does")
    @MainActor
    func intentWaitsForBurrow() async throws {
        let rig = try await Rig.make()
        try await rig.install()
        let data = FakeBurrow(.fresh("Player")).burrow.data
        try await data.register(DataKinds.all)
        await rig.installer.connect(data)
        let key = InstallIntent(device: rig.device.id, title: rig.title, wanted: true, at: Date()).recordKey
        try await eventually { try await data.values(in: LatestRecords<String, InstallIntent>(InstallIntent.self))[key]?.wanted == true }
        await rig.finish()
    }
}

actor Watched {
    private var seen: [InstallState.Preparation] = []
    private var task: Task<Void, Never>?

    init(_ installer: GameInstaller, _ title: TitleID) {
        let progress = installer.progress()
        Task { await self.watch(progress, title) }
    }

    private func watch(_ progress: AsyncStream<InstallProgress>, _ title: TitleID) {
        task = Task {
            for await report in progress where report.title == title { seen.append(report.preparation) }
        }
    }

    func phases() -> [InstallState.Preparation] {
        seen
    }
}
