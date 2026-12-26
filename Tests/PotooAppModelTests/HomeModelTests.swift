import Foundation
@testable import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct HomeModelTests {
    @Test func anEmptyLibraryFeaturesNothing() async throws {
        let services = try await TestWorld.services(.empty, deviceClass: .iPhone)
        let library = LibraryModel(services: services)
        await library.reload()
        let home = HomeModel(library: library, play: PlayModel(services: services))
        #expect(home.features.isEmpty)
        #expect(home.continuePlaying.isEmpty)
    }

    @Test func theLastPlayedGameLeadsAndContinuesPlaying() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let library = LibraryModel(services: services)
        await library.reload()
        let home = HomeModel(library: library, play: PlayModel(services: services))
        let first = try #require(home.features.first)
        #expect(first.id == FakeSamples.lanternValley.title)
        #expect(first.action == .play)
        guard case .lastPlayed = first.reason else { Issue.record("expected last played, got \(first.reason)"); return }
        #expect(home.continuePlaying.isEmpty)
    }

    @Test func theLastPlayedLeadsThenUpdatedAddedAndPreparing() {
        let played = Sample.game("played", lastPlayed: Sample.day(3), installed: true)
        let older = Sample.game("older", lastPlayed: Sample.day(1), installed: true)
        let updated = Sample.game("updated", installed: true, awaitingFirstLaunch: true, fallback: true)
        let added = Sample.game("added", installed: true, awaitingFirstLaunch: true)
        let preparing = Sample.game("preparing", preparation: .placing)

        let features = Feature.pick(from: [preparing, added, updated, older, played], limit: 10)

        #expect(features.map(\.id) == [played.id, updated.id, added.id, preparing.id, older.id])
        #expect(features[1].reason == .updated)
        #expect(features[2].reason == .added)
        #expect(features[3].action == .stop(isStoppable: false))
    }

    @Test func aPlayerWithNothingToShowSeesTheGamesOnThisDevice() {
        let installed = [Sample.game("zinnia", installed: true), Sample.game("aster", installed: true), Sample.game("offered")]
        let features = Feature.pick(from: installed, limit: 5)
        #expect(features.map(\.id) == ["aster", "zinnia"])
        #expect(features.map(\.reason) == [.notPlayed, .notPlayed])
        #expect(features[0].action == .play)

    }

    @Test func everyGameOnThisDeviceIsOnHomeWhateverThePlayerPlayedElsewhere() {
        let unplayed = ["zinnia", "aster", "marigold", "fern"].map { Sample.game(TitleID($0), installed: true) }
        let played = (1...3).map { Sample.game(TitleID("played-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let gone = Sample.game("gone", lastPlayed: Sample.day(5))
        let offered = Sample.game("offered")
        let games = unplayed + played + [gone, offered]

        let features = Feature.pick(from: games, limit: HomeModel.featureLimit)
        #expect(features.map(\.id) == ["gone", "played-3", "played-2", "played-1", "aster"])
        #expect(features.last?.reason == .notPlayed)

        let shelf = Feature.onHome(games, besides: features)
        #expect(shelf.map(\.id) == ["fern", "marigold", "zinnia"])
        #expect(Set(features.map(\.id) + shelf.map(\.id)).isSuperset(of: games.filter(\.isInstalled).map(\.id)))
    }

    @Test func aGameBeingPreparedLeadsWithItsPreparationInsteadOfPlay() {
        let switching = Sample.game("switching", lastPlayed: Sample.day(3), installed: true, preparation: .building(nil))
        let features = Feature.pick(from: [switching], limit: 3)
        #expect(features.map(\.id) == [switching.id])
        #expect(features[0].action == .stop(isStoppable: true))
    }

    @Test func aGameBeingPreparedSaysSoWhateverElseIsNewWithIt() {
        let games = [
            Sample.game("a", lastPlayed: Sample.day(3), installed: true, preparation: .building(.queued(ahead: 2))),
            Sample.game("b", installed: true, awaitingFirstLaunch: true, fallback: true, preparation: .building(nil)),
            Sample.game("c", installed: true, awaitingFirstLaunch: true, preparation: .downloadable),
        ]
        #expect(Feature.pick(from: games, limit: 5).map(\.reason) == [.preparing, .preparing, .preparing])
        let now = NowPlaying(title: "b", since: Sample.day(4), room: nil)
        #expect(Feature.pick(from: games, now: now, limit: 5).first?.reason == .now(now))
    }

    @Test func eachGameAppearsOnceAndTheLimitHolds() {
        let games = (1...8).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let features = Feature.pick(from: games, limit: HomeModel.featureLimit)
        #expect(features.count == HomeModel.featureLimit)
        #expect(Set(features.map(\.id)).count == features.count)
        #expect(features.map(\.id) == [8, 7, 6, 5, 4].map { TitleID("game-\($0)") })
    }

    @Test func theChosenGameStaysChosenWhenTheGamesReorder() {
        let games = (1...4).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let before = Feature.pick(from: games, limit: HomeModel.featureLimit)
        let chosen = TitleID("game-2")
        #expect(Feature.position(of: chosen, in: before) == 2)

        let replayed = games.map { $0.id == TitleID("game-1") ? Sample.game($0.id, lastPlayed: Sample.day(9), installed: true) : $0 }
        let after = Feature.pick(from: replayed, limit: HomeModel.featureLimit)

        #expect(after.map(\.id) != before.map(\.id))
        #expect(Feature.chosen(chosen, in: after) == chosen)
        #expect(after[Feature.position(of: chosen, in: after)].id == chosen)
        #expect(Feature.position(of: chosen, in: after) == 3)
    }

    @Test func aGameThatLeavesTheLeadHandsTheChoiceToTheFirst() {
        let games = (1...2).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let features = Feature.pick(from: games, limit: HomeModel.featureLimit)
        #expect(Feature.chosen(TitleID("gone"), in: features) == TitleID("game-2"))
        #expect(Feature.chosen(nil, in: features) == TitleID("game-2"))
        #expect(Feature.chosen(nil, in: []) == nil)
        #expect(Feature.position(of: TitleID("gone"), in: features) == 0)
    }

    @Test func startingAGameChoosesItWhereverItWas() {
        let games = (1...4).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let started = TitleID("game-1")
        let playing = Feature.pick(from: games, now: NowPlaying(title: started, since: Sample.day(10), room: nil), limit: HomeModel.featureLimit)

        let chosen = Feature.chosen(TitleID("game-3"), in: playing, started: started)

        #expect(chosen == started)
        #expect(Feature.position(of: chosen, in: playing) == 0)
        #expect(Feature.chosen(TitleID("game-3"), in: playing, started: TitleID("elsewhere")) == TitleID("game-3"))
    }

    @Test func continuePlayingLeavesOutTheGamesTheCardsShow() {
        let games = (1...8).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let features = Feature.pick(from: games, limit: HomeModel.featureLimit)
        let rest = Feature.onHome(games, besides: features)
        #expect(rest.map(\.id) == [3, 2, 1].map { TitleID("game-\($0)") })
    }
}

@Suite(.timeLimit(.minutes(1)))
struct GameMainActionTests {
    @Test func aGameThatIsNotBeingPreparedPlaysOrInstalls() {
        #expect(Sample.game("a", installed: true).mainAction(now: nil) == .play)
        #expect(Sample.game("b").mainAction(now: nil) == .install)
    }

    @Test func onlyALeadWhoseButtonDoesSomethingElseHasADetailsButton() {
        let features = Feature.pick(from: [Sample.game("a", lastPlayed: Sample.day(2), installed: true), Sample.game("b", lastPlayed: Sample.day(1))], limit: 2)
        #expect(features.map(\.hasDetailsButton) == [true, false])
    }

    @Test func aPreparationUnderWayTakesTheMainButtonAndPlayStaysInTheMenuOnly() {
        for preparation in [InstallState.Preparation.building(nil), .downloadable] {
            let updating = Sample.game("updating", installed: true, preparation: preparation)
            #expect(updating.mainAction(now: nil) == .stop(isStoppable: true))
            #expect(updating.mainAction(now: nil).isEnabled)
            #expect(updating.canPlayWhilePreparing)
        }
        let first = Sample.game("first", preparation: .building(nil))
        #expect(first.mainAction(now: nil) == .stop(isStoppable: true))
        #expect(!first.canPlayWhilePreparing)
    }

    @Test func aCoverPlaysTheInstalledBuildWhileANewerOneIsPreparedAndOtherwiseOpensThePage() {
        #expect(Sample.game("installed", installed: true).coverAction(now: nil) == .play)
        #expect(Sample.game("absent").coverAction(now: nil) == .view)
        for preparation in [InstallState.Preparation.building(nil), .downloadable, .placing] {
            #expect(Sample.game("updating", installed: true, preparation: preparation).coverAction(now: nil) == .play)
            #expect(Sample.game("first", preparation: preparation).coverAction(now: nil) == .view)
        }
    }

    @Test func aBuildBeingLaidOutCantBeStopped() {
        let placing = Sample.game("placing", installed: true, preparation: .placing)
        #expect(placing.mainAction(now: nil) == .stop(isStoppable: false))
        #expect(!placing.mainAction(now: nil).isEnabled)
    }

    @Test func aPreparationThatFailedLeavesTheMainButtonAsItWas() {
        let failed = InstallState.Preparation.failed(Reason(NSError(domain: "test", code: 1)))
        #expect(Sample.game("kept", installed: true, preparation: failed).mainAction(now: nil) == .play)
        #expect(Sample.game("never", preparation: failed).mainAction(now: nil) == .view)
    }

    @Test func stoppingAPreparationAsksFirstAndGivesTheMainButtonBack() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        await app.library.reload()
        let racers = FakeSamples.harborRacers.title
        let before = try #require(app.library.games.first { $0.id == racers })
        #expect(before.mainAction(now: nil) == .stop(isStoppable: true))

        app.confirmStop(racers)
        #expect(app.presented == .confirmation(.stop(before)))
        await app.library.stopPreparing(racers)
        await app.library.reload()
        #expect(try #require(app.library.games.first { $0.id == racers }).mainAction(now: nil) == .install)
        #expect(try #require(app.library.games.first { $0.id == FakeSamples.lanternValley.title }).mainAction(now: nil) == .play)
    }
}

private enum Sample {
    static func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 86_400) }

    static func game(_ title: TitleID, lastPlayed: Date? = nil, installed: Bool = false, awaitingFirstLaunch: Bool = false, fallback: Bool = false, preparation: InstallState.Preparation? = nil) -> Game {
        let entry = LibraryEntry(title: title, name: LocalizedText(["en": title.rawValue]), host: "host", added: day(0))
        let records = lastPlayed.map { [PlayRecord(session: SessionID("s-\(title.rawValue)"), title: title, device: "device", gameBuild: "b1", started: $0, playable: $0, ended: $0, outcome: .exited)] } ?? []
        let install = InstallState(
            title: title,
            current: installed ? build(title, "current") : nil,
            awaitingFirstLaunch: awaitingFirstLaunch,
            fallback: fallback ? build(title, "previous") : nil,
            preparation: preparation
        )
        return Game(item: LibraryItem(entry: entry), install: install, records: records, cover: nil)
    }

    static func build(_ title: TitleID, _ request: String) -> InstalledBuild {
        let artifact = ArtifactManifest(engine: "made-up", engineCommit: "c1", title: title, gameBuild: "b1", buildKey: Digest("sha256:\(request)"), chunks: [])
        return InstalledBuild(request: BuildRequestID(request), artifact: artifact, files: [:], folder: URL(filePath: "/nowhere"))
    }
}
