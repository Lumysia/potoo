import Foundation
import PotooBuildHost
import PotooInterface
import PotooSystem
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BuildServiceTests {
    @Test func importingFreezesContentUnderItsDigest() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let first = try await fixture.source("game.nsp", "base game")
        let again = try await fixture.source("copy.nsp", "base game")
        #expect(first == again)
        #expect(first == Digest.sha256(of: Data("base game".utf8)))
        try Data("changed in place".utf8).write(to: fixture.root.appending(path: "originals/game.nsp"))
        let stored = try Data(contentsOf: try fixture.host.layout.sources.url(of: first))
        #expect(String(decoding: stored, as: UTF8.self) == "base game")
    }

    @Test func theCatalogGroupsPackagesByGame() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Puzzle Game[0100000000010000][v0].nsp", "0100000000010000 base 0 shown=1.0.0")
        let update = try await fixture.source("Puzzle Game Update.nsp", "0100000000010000 update 131072")
        let dlc = try await fixture.source("Puzzle Game [Puzzle Pack] [0100000000011001][v65536][US].nsp", "0100000000010000 dlc 0")
        let other = try await fixture.source("Racer.xci", "0100000000020000 base 0")
        _ = try await fixture.source("orphan-update.nsp", "0100000000030000 update 65536")
        _ = try await fixture.source("speed.ips", "a code patch")
        let catalog = try await fixture.host.catalog()
        #expect(catalog.games.map(\.title) == ["0100000000010000", "0100000000020000"])
        let game = catalog.games[0]
        #expect(game.name == "Puzzle Game")
        #expect(game.base == base)
        let everywhere: [EngineID: [DeviceClass]] = ["test-engine": DeviceClass.allCases]
        #expect(game.versions == [HostGame.Version(update: nil, number: 0, display: "1.0.0", engines: everywhere), HostGame.Version(update: update, number: 131_072, engines: everywhere)])
        #expect(game.dlc == [HostGame.Content(digest: dlc, name: "Puzzle Pack")])
        #expect(catalog.games[1].base == other)
        #expect(catalog.engines.map(\.current) == ["abc1234"])
    }

    @Test(arguments: [
        ("Island Life - Island Life - Seaside Resort [0100000000011001][v0].nsp", "Seaside Resort"),
        ("Island Life Seaside Resort.nsp", "Seaside Resort"),
        ("Island-Life_Deluxe Edition.nsp", "Deluxe Edition"),
        ("Island Lifeguard Pack.nsp", "Island Lifeguard Pack"),
        ("Island Life.nsp", "Island Life"),
        ("Seaside Resort [0100000000011001].nsp", "Seaside Resort"),
    ])
    func anAddOnIsNamedWithoutTheNameOfItsGame(file: String, shown: String) async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.source("island.nsp", "0100000000010000 base 0 name:en-US=Island_Life™")
        let dlc = try await fixture.source(file, "0100000000010000 dlc 0")
        let game = try await fixture.host.catalog().games[0]
        #expect(game.dlc == [HostGame.Content(digest: dlc, name: LocalizedText(stringLiteral: shown))])
    }

    @Test func aGameIsNamedByItsOwnDataAndOnlyWithoutItByItsFileName() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0 name:en-US=Puzzle_Game:_Deluxe")
        _ = try await fixture.source("Puzzle Game Update.nsp", "0100000000010000 update 131072 name:en-US=Puzzle_Game:_Deluxe name:zh-Hans=益智游戏")
        _ = try await fixture.source("Racer + Bonus [0100000000020000][1.0.0][0][11.0.0].nsp", "0100000000020000 base 0")
        let games = try await fixture.host.catalog().games
        #expect(games[0].name == LocalizedText(["en-US": "Puzzle Game: Deluxe", "zh-Hans": "益智游戏"]))
        #expect(games[0].name.resolved(for: ["zh-Hans-CN"]) == "益智游戏")
        #expect(games[0].name.resolved(for: ["en-GB"]) == "Puzzle Game: Deluxe")
        #expect(games[1].name == "Racer + Bonus")
    }

    @Test func aGameShowsItsNewestPackagesArtAndAnotherTransportGetsItOffered() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        _ = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0 en-US=old ja=old-ja")
        _ = try await fixture.source("Puzzle Game Update.nsp", "0100000000010000 update 131072 en-US=new zh-Hans=new-hans")
        _ = try await fixture.source("Racer.nsp", "0100000000020000 base 0")
        let catalog = try await fixture.host.catalog()
        let covers = catalog.games[0].covers
        #expect(Set(covers.keys) == ["en-US", "zh-Hans"])
        #expect(covers["en-US"] == CoverImage(digest: Digest("file:" + Digest.sha256(of: Data("new".utf8)).rawValue), size: 3))
        #expect(catalog.games[1].covers.isEmpty)

        fixture.transport.setPrefix("burrow:")
        #expect(try await fixture.host.catalog().games[0].covers.isEmpty)
        try await fixture.host.describeControl()
        #expect(try await fixture.host.catalog().games[0].covers["zh-Hans"]?.digest.rawValue.hasPrefix("burrow:") == true)
    }

    @Test func aGameGetsItsWideArtOnceAndAnUnknownAnswerIsAskedAgain() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.setShopArt(.banner, Data("wide".utf8), for: "0100000000010000")
        _ = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0 en-US=own")
        fixture.engine.setShopOffline(true)
        _ = try await fixture.source("Racer.nsp", "0100000000020000 base 0 en-US=own")
        _ = try await fixture.source("Quiz.nsp", "0100000000030000 base 0 en-US=own")
        #expect(fixture.engine.shopAsks(.banner) == ["0100000000010000", "0100000000020000", "0100000000020000"])

        try await fixture.host.describeControl()
        #expect(fixture.engine.shopAsks(.banner).count == 3, "reading the games waits for no shop")
        #expect(try await !fixture.host.findShopArt(), "a shop out of reach is asked again")

        fixture.engine.setShopOffline(false)
        _ = try await fixture.source("Puzzle Game Update.nsp", "0100000000010000 update 131072")
        let catalog = try await fixture.host.catalog()
        #expect(catalog.games[0].banner == CoverImage(digest: Digest("file:" + Digest.sha256(of: Data("wide".utf8)).rawValue), size: 4))
        #expect(catalog.games[1].banner == nil)

        #expect(try await fixture.host.findShopArt())
        #expect(fixture.engine.shopAsks(.banner) == ["0100000000010000", "0100000000020000", "0100000000020000", "0100000000020000", "0100000000020000", "0100000000030000"])
    }

    @Test func aGameWithoutArtInItsFilesGetsItsShopCover() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.setShopArt(.cover, Data("square".utf8), for: "0100000000010000")
        fixture.engine.setShopArt(.cover, Data("unused".utf8), for: "0100000000020000")
        let bare = try await fixture.source("Puzzle Game.nup", "0100000000010000 base 0")
        let own = try await fixture.source("Racer.nsp", "0100000000020000 base 0 en-US=own")
        let catalog = try await fixture.host.catalog()
        #expect(catalog.games[0].covers == ["en-US": CoverImage(digest: Digest("file:" + Digest.sha256(of: Data("square".utf8)).rawValue), size: 6)])
        #expect(catalog.games[1].covers["en-US"]?.size == 3)
        #expect(fixture.engine.shopAsks(.cover) == ["0100000000010000"])

        for (count, game) in [("0100000000010000", bare), ("0100000000020000", own)].enumerated() {
            try await fixture.host.receive(fixture.request(fixture.manifest(title: TitleID(game.0), base: game.1)), from: "alice")
            try await eventually { fixture.engine.builds.count == count + 1 }
        }
        #expect(try fixture.engine.builds.map { try $0.cover.map { try Data(contentsOf: $0) } } == [Data("square".utf8), nil])
    }

    @Test func removingAHostKnowsEverythingItPutsInItsBuildsFolder() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        await fixture.host.waitUntilIdle()
        let made = Set(try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)).subtracting(["originals"])
        #expect(made.isSuperset(of: ["host.sqlite", "sources", "chunks"]))
        #expect(made.subtracting(HostData.buildItems + ["library"]) == [])
    }

    @Test func equalManifestsShareOneJob() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        let manifest = fixture.manifest(base: base)
        fixture.engine.hold()
        let first = fixture.request(manifest, device: "phone")
        let second = fixture.request(manifest, device: "tablet")
        try await fixture.host.receive(first, from: "alice")
        try await eventually { fixture.engine.isHeld }
        try await fixture.host.receive(second, from: "bob")
        fixture.engine.release()
        await fixture.host.waitUntilIdle()

        #expect(fixture.engine.builds.count == 1)
        let accepted = fixture.transport.messages(BuildAccepted.self)
        #expect(accepted.map(\.request) == [first.id, second.id])
        #expect(Set(accepted.map(\.job)).count == 1)
        let finished = fixture.transport.messages(BuildFinished.self)
        #expect(Set(finished.map(\.request)) == [first.id, second.id])
        guard case .built(let artifact) = try #require(finished.first).result else { Issue.record("not built"); return }
        #expect(artifact.chunks.map(\.role) == [.gameData, .code, .shaderLibrary])
        #expect(artifact.gameBuild == "build-1")
        for chunk in artifact.chunks {
            let stored = Digest(String(chunk.digest.rawValue.dropFirst("file:".count)))
            #expect(chunk.digest.rawValue.hasPrefix("file:"))
            #expect(fixture.host.layout.chunks.contains(stored))
        }
    }

    @Test func aFinishedManifestIsAnsweredWithoutBuilding() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        let repeatRequest = fixture.request(manifest, device: "mac")
        try await fixture.host.receive(repeatRequest, from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.engine.builds.count == 1)
        let answers = fixture.transport.messages(BuildFinished.self).filter { $0.request == repeatRequest.id }
        #expect(answers.count == 1)
        #expect(fixture.transport.messages(BuildAccepted.self).count == 1)
    }

    @Test func chunkMessagesCarryTheStoredFilesTheyName() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        await fixture.host.waitUntilIdle()

        let finished = try #require(fixture.transport.deliveries.first { $0.kind == BuildFinished.descriptor.name })
        guard case .built(let artifact) = try BuildFinished.decoded(from: finished.payload, version: 1).result else {
            Issue.record("the build failed")
            return
        }
        let stored = try artifact.chunks.map { chunk in try fixture.host.layout.chunks.url(of: Digest(String(chunk.digest.rawValue.dropFirst("file:".count)))) }
        #expect(finished.files.map(\.standardizedFileURL) == stored.map(\.standardizedFileURL))
        #expect(fixture.transport.deliveries.filter { $0.kind == BuildAccepted.descriptor.name }.allSatisfy { $0.files.isEmpty })
    }

    @Test func theStoreIndexNamesTheFileBehindEveryChunkTheHostOffers() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        #expect(try await fixture.host.storeIndex().files.isEmpty)
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        await fixture.host.waitUntilIdle()

        let finished = try #require(fixture.transport.deliveries.first { $0.kind == BuildFinished.descriptor.name })
        guard case .built(let artifact) = try BuildFinished.decoded(from: finished.payload, version: 1).result else {
            Issue.record("the build failed")
            return
        }
        let index = try await fixture.host.storeIndex()
        #expect(index.files.count == Set(artifact.chunks.map(\.digest)).count)
        for chunk in artifact.chunks {
            let path = try #require(index.files[chunk.digest.rawValue])
            #expect(path == (try await fixture.host.storedFile(of: chunk.digest))?.path)
            #expect(FileManager.default.fileExists(atPath: path))
        }
    }

    @Test func aBuildStoredUnderAnotherTransportIsBuiltAgain() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        fixture.transport.setPrefix("burrow:")
        let later = fixture.request(manifest, device: "mac")
        try await fixture.host.receive(later, from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.engine.builds.count == 2)
        let answer = try #require(fixture.transport.messages(BuildFinished.self).last { $0.request == later.id })
        guard case .built(let artifact) = answer.result else {
            Issue.record("the build failed")
            return
        }
        #expect(artifact.chunks.allSatisfy { $0.digest.rawValue.hasPrefix("burrow:") })
    }

    @Test func aRepeatedRequestIdIsIgnored() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        try await fixture.host.receive(request, from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 1)
        #expect(fixture.transport.messages(BuildFinished.self).count == 1)
    }

    @Test func aNewToolchainBuildsAgainFromTheEarlierFolder() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        fixture.engine.setToolchain("2")
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.engine.builds.count == 2)
        let jobs = try await fixture.host.jobs()
        #expect(jobs.map(\.state) == ["built", "built"])
        #expect(jobs[0].buildKey != jobs[1].buildKey)
        #expect(jobs[1].clonedFrom?.hasPrefix("build ") == true)
        let steps = try await fixture.host.steps(of: jobs[1].id)
        #expect(steps.first { !$0.summary.hasPrefix("host") }?.reused == true)
        #expect(steps.filter { $0.summary.hasPrefix("host") }.map(\.name) == ["read the toolchain", "stage the sources and the build folder", "store the chunks"])
    }

    @Test func sourcesAreStagedByContentSoAChangedModReusesTheRest() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Some Game [v0].nsp", "0100000000010000 base 0")
        let update = try await fixture.source("Some Game [v65536].nsp", "0100000000010000 update 65536")
        let mod = try await fixture.codeMod("fast.ips", "patch")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, update: update)), from: "alice")
        await fixture.host.waitUntilIdle()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, update: update, codeMods: [mod])), from: "alice")
        await fixture.host.waitUntilIdle()

        let builds = fixture.engine.builds
        #expect(builds.count == 2)
        #expect(builds[0].packageFolder == builds[1].packageFolder)
        let names = try FileManager.default.contentsOfDirectory(atPath: builds[0].packageFolder.path).sorted()
        #expect(names == [try ContentStore.fileName(of: base) + ".nsp", try ContentStore.fileName(of: update) + ".nsp"].sorted())
        let staged = builds[0].packageFolder.appending(path: try ContentStore.fileName(of: base) + ".nsp")
        let date = try FileManager.default.attributesOfItem(atPath: staged.path)[.modificationDate] as? Date
        #expect(date == Date(timeIntervalSince1970: 946_684_800))
        #expect(builds[1].codeMods.map(\.lastPathComponent) == [try ContentStore.fileName(of: mod)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: builds[1].codeMods[0].path) == ["fast.ips"], "a patch keeps the name it came with, which says what it is for")
        let steps = try await fixture.host.steps(of: try await fixture.host.jobs()[1].id)
        #expect(steps.first { !$0.summary.hasPrefix("host") }?.reused == true)
    }

    @Test func cancellingStopsAJobOnlyWhenNobodyElseWaits() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        fixture.engine.hold()
        let first = fixture.request(manifest, device: "phone")
        let second = fixture.request(manifest, device: "tablet")
        try await fixture.host.receive(first, from: "alice")
        try await fixture.host.receive(second, from: "bob")
        try await eventually { fixture.engine.isHeld }
        try await fixture.host.cancel(first.id, from: "alice")
        try await fixture.host.cancel(second.id, from: "alice")
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["built"])
        #expect(fixture.transport.messages(BuildFinished.self).map(\.request) == [second.id])

        fixture.engine.hold()
        let third = fixture.request(fixture.manifest(base: try await fixture.source("other.nsp", "0100000000010000 base 0 other")), device: "phone")
        try await fixture.host.receive(third, from: "alice")
        try await eventually { fixture.engine.isHeld }
        try await fixture.host.cancel(third.id, from: "alice")
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["built", "cancelled"])
    }

    @Test func aFailedBuildReportsItsStepAndTheRetryStartsFromItsFolder() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        fixture.engine.failNext(at: "compile")
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        let failure = try #require(fixture.transport.messages(BuildFinished.self).first)
        guard case let .failed(step, logTail, reason) = failure.result else { Issue.record("not failed"); return }
        #expect(step == "compile")
        #expect(logTail == ["boom"])
        #expect(reason == .buildFailed)

        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        let jobs = try await fixture.host.jobs()
        #expect(jobs.map(\.state) == ["failed", "built"])
        #expect(jobs[1].clonedFrom == "job \(jobs[0].id.rawValue)")
        #expect(try await fixture.host.steps(of: jobs[1].id).first { !$0.summary.hasPrefix("host") }?.reused == true)
    }

    @Test func aFailedAttemptAtAnotherEngineCommitIsTheStartingPointForTheSameGame() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        fixture.engine.failNext(at: "compile")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, engineCommit: "abc1234")), from: "alice")
        await fixture.host.waitUntilIdle()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, engineCommit: "def5678")), from: "alice")
        await fixture.host.waitUntilIdle()

        let jobs = try await fixture.host.jobs()
        #expect(jobs.map(\.state) == ["failed", "built"])
        #expect(jobs[1].clonedFrom == "job \(jobs[0].id.rawValue)")
        let steps = try await fixture.host.steps(of: jobs[1].id)
        let staging = try #require(steps.first { $0.name == "stage the sources and the build folder" })
        #expect(staging.summary.contains("failed attempt at engine abc1234"))
        #expect(steps.first { !$0.summary.hasPrefix("host") }?.reused == true)
    }

    @Test func aFailedAttemptOfAnotherGameFileSetIsNotTheStartingPoint() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.failNext(at: "compile")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("one.nsp", "0100000000010000 base 0 one"))), from: "alice")
        await fixture.host.waitUntilIdle()
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("two.nsp", "0100000000010000 base 0 two"), engineCommit: "def5678")), from: "alice")
        await fixture.host.waitUntilIdle()

        let jobs = try await fixture.host.jobs()
        #expect(jobs[1].clonedFrom == nil)
        let staging = try #require(try await fixture.host.steps(of: jobs[1].id).first { $0.name == "stage the sources and the build folder" })
        #expect(staging.summary.contains("an empty folder"))
    }

    @Test func theStepSaysWhatTheEngineNotedWhileItRan() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.noteNext("[NOTE] cached shader libraries cannot be reused (a -> b): the translation chain changed")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))), from: "alice")
        await fixture.host.waitUntilIdle()
        let job = try #require(try await fixture.host.jobs().first)
        let steps = try await fixture.host.steps(of: job.id)
        #expect(steps.first { $0.name == "compile" }?.summary == "compiled; [NOTE] cached shader libraries cannot be reused (a -> b): the translation chain changed")
        #expect(steps.first { $0.name == "unpack" }?.summary == "unpacked")
    }

    @Test func aStoppedHostRunsTheInterruptedJobAgainWhenItStarts() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.hold()
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        try await eventually { fixture.engine.isHeld }
        await fixture.host.stop()
        #expect(try await fixture.host.jobs().map(\.state) == ["queued"])
        #expect(fixture.transport.messages(BuildFinished.self).isEmpty)

        let restarted = try BuildService(layout: HostLayout(root: fixture.root, home: fixture.root), engines: [fixture.setup], transport: fixture.transport)
        try await restarted.resume()
        await restarted.waitUntilIdle()
        #expect(fixture.transport.messages(BuildFinished.self).map(\.request) == [request.id])
        #expect(fixture.engine.builds.count == 2)
        #expect(try await restarted.steps(of: try await restarted.jobs()[0].id).contains { $0.name == "unpack" && $0.reused == true })
    }

    @Test func aBuildWhoseEngineWasStoppedFromOutsideGoesOnFromWhereItWas() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.failNext(at: "compile", with: .cancelled)
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        await fixture.host.waitUntilIdle()
        let finished = fixture.transport.messages(BuildFinished.self)
        #expect(finished.map(\.request) == [request.id])
        #expect(finished.allSatisfy { if case .built = $0.result { true } else { false } })
        #expect(fixture.engine.builds.count == 2)
        #expect(try await fixture.host.jobs().map(\.state) == ["built"])
        #expect(try await fixture.host.steps(of: try await fixture.host.jobs()[0].id).contains { $0.name == "unpack" && $0.reused == true })
    }

    @Test func aGameOnTheHostsMacPutsTheBuildOffUntilItEnds() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let game = URL(filePath: "/Applications/Game.app"), other = URL(filePath: "/Applications/Notes.app")
        fixture.engine.hold()
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        try await eventually { fixture.engine.isHeld }
        await fixture.host.makeWay(for: [other])
        #expect(fixture.engine.isHeld)

        await fixture.host.makeWay(for: [other, game])
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["queued"])
        #expect(fixture.transport.messages(BuildFinished.self).isEmpty)
        #expect(fixture.transport.statuses.last?.paused == .hostPlaying)
        #expect(fixture.transport.statuses.last?.queued == 1)
        #expect(fixture.transport.statuses.last?.jobs.isEmpty == true)
        #expect(try await fixture.host.activity().paused == .hostPlaying)

        let second = fixture.request(fixture.manifest(base: try await fixture.source("second.nsp", "0100000000010000 base 0 second")))
        try await fixture.host.receive(second, from: "bob")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 1)
        #expect(fixture.transport.messages(BuildAccepted.self).map(\.request) == [request.id, second.id])
        #expect(fixture.transport.statuses.last?.queued == 2)

        await fixture.host.makeWay(for: [other])
        await fixture.host.waitUntilIdle()
        #expect(fixture.transport.messages(BuildFinished.self).map(\.request) == [request.id, second.id])
        #expect(try await fixture.host.jobs().map(\.state) == ["built", "built"])
        #expect(fixture.transport.statuses.last?.paused == nil)
        #expect(try await fixture.host.activity().paused == nil)
    }

    @Test func aQueuedBuildIsToldHowLongItTakes() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("game.nsp", "0100000000010000 base 0")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        await fixture.host.waitUntilIdle()
        fixture.engine.hold()
        let other = fixture.request(fixture.manifest(base: try await fixture.source("other.nsp", "0100000000010000 base 0 other")))
        try await fixture.host.receive(other, from: "alice")
        try await eventually { fixture.engine.isHeld }
        fixture.engine.setToolchain("2")
        let again = fixture.request(fixture.manifest(base: base))
        try await fixture.host.receive(again, from: "alice")
        try await eventually {
            guard case .queued(ahead: 1, remaining: .some) = fixture.transport.statuses.last?.standing(of: again.id, after: nil) else { return false }
            return true
        }
        fixture.engine.release()
        await fixture.host.waitUntilIdle()
    }

    @Test func everyRequestIsToldItsPlaceBehindTheRunningBuild() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.hold()
        let first = fixture.request(fixture.manifest(base: try await fixture.source("first.nsp", "0100000000010000 base 0 first")))
        try await fixture.host.receive(first, from: "alice")
        try await eventually { fixture.engine.isHeld }
        let manifests = [fixture.manifest(base: try await fixture.source("second.nsp", "0100000000010000 base 0 second")), fixture.manifest(base: try await fixture.source("third.nsp", "0100000000010000 base 0 third"))]
        let second = fixture.request(manifests[0]), third = fixture.request(manifests[1]), joined = fixture.request(manifests[1])
        try await fixture.host.receive(second, from: "bob")
        try await fixture.host.receive(third, from: "alice")
        try await fixture.host.receive(joined, from: "bob")
        let places = { (id: BuildRequestID) in fixture.transport.statuses.last?.standing(of: id, after: nil) }
        #expect(places(second.id) == .queued(ahead: 1))
        #expect(places(third.id) == .queued(ahead: 2))
        #expect(places(joined.id) == .queued(ahead: 2))

        try await fixture.host.cancel(second.id, from: "bob")
        #expect(places(second.id) == nil)
        #expect(places(third.id) == .queued(ahead: 1))
        try await fixture.host.cancel(first.id, from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.transport.statuses.last?.queue?.isEmpty == true)
    }

    @Test func aPausedHostWithNothingToBuildSaysNothing() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        await fixture.host.makeWay(for: [URL(filePath: "/Applications/Game.app")])
        #expect(fixture.transport.statuses.last?.paused == nil)
    }

    @Test func cancellingAJobThatIsMakingWayEndsIt() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.hold()
        let request = fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0")))
        try await fixture.host.receive(request, from: "alice")
        try await eventually { fixture.engine.isHeld }
        await fixture.host.pause(for: .hostPlaying)
        try await fixture.host.cancel(request.id, from: "alice")
        await fixture.host.waitUntilIdle()
        await fixture.host.pause(for: nil)
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.jobs().map(\.state) == ["cancelled"])
        #expect(fixture.engine.builds.count == 1)
    }

    @Test func aMissingSourceFailsBeforeTheEngineRuns() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: .sha256(of: Data("never imported".utf8)))
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.isEmpty)
        let failure = try #require(fixture.transport.messages(BuildFinished.self).first)
        guard case let .failed(_, _, reason) = failure.result else { Issue.record("not failed"); return }
        #expect(reason.code == Reason.notFound.code)
    }

    @Test func aPersonWhoCantBeReachedDoesntHoldUpOthers() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let manifest = fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))
        fixture.transport.setUnreachable(["gone"])
        try await fixture.host.receive(fixture.request(manifest, device: "old"), from: "gone")
        await fixture.host.waitUntilIdle()
        let later = fixture.request(manifest, device: "phone")
        try await fixture.host.receive(later, from: "alice")
        await fixture.host.waitUntilIdle()

        #expect(fixture.transport.messages(BuildFinished.self).map(\.request) == [later.id])
        fixture.transport.setUnreachable([])
        await fixture.host.flush()
        #expect(fixture.transport.messages(BuildFinished.self).count == 2)
    }

    @Test func messagesWaitInTheOutboxUntilTheTransportTakesThem() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.transport.setFailing(true)
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("game.nsp", "0100000000010000 base 0"))), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.transport.deliveries.isEmpty)
        fixture.transport.setFailing(false)
        await fixture.host.flush()
        #expect(fixture.transport.deliveries.map(\.kind) == [BuildAccepted.descriptor.name, BuildFinished.descriptor.name])
        await fixture.host.flush()
        #expect(fixture.transport.deliveries.count == 2)
    }
}
