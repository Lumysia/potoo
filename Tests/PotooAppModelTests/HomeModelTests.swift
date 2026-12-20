import Foundation
@testable import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct HomeModelTests {
    @Test func anEmptyLibraryFeaturesNothing() async throws {
        let library = LibraryModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        await library.reload()
        let home = HomeModel(library: library, friends: nil)
        #expect(home.features.isEmpty)
        #expect(home.continuePlaying.isEmpty)
    }

    @Test func theLastPlayedGameLeadsAndContinuesPlaying() async throws {
        let library = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await library.reload()
        let home = HomeModel(library: library, friends: nil)
        let first = try #require(home.features.first)
        #expect(first.id == FakeSamples.lanternValley.title)
        #expect(first.action == .play)
        guard case .lastPlayed = first.reason else { Issue.record("expected last played, got \(first.reason)"); return }
        #expect(home.continuePlaying.isEmpty)
    }

    @Test func aJoinableRoomComesFirstThenLastPlayedUpdatedAddedAndPreparing() {
        let played = Sample.game("played", lastPlayed: Sample.day(3), installed: true)
        let older = Sample.game("older", lastPlayed: Sample.day(1), installed: true)
        let updated = Sample.game("updated", installed: true, awaitingFirstLaunch: true, fallback: true)
        let added = Sample.game("added", installed: true, awaitingFirstLaunch: true)
        let preparing = Sample.game("preparing", preparation: .placing)
        let room = Feature.OpenRoom(room: Sample.room(for: older.id), host: "Robin")

        let features = Feature.pick(from: [preparing, added, updated, older, played], rooms: [room], limit: 10)

        #expect(features.map(\.id) == [older.id, played.id, updated.id, added.id, preparing.id])
        #expect(features[0].reason == .room(room))
        #expect(features[0].action == .join(room.room.pass))
        #expect(features[2].reason == .updated)
        #expect(features[3].reason == .added)
        #expect(features[4].action == .stop(isStoppable: false))
    }

    @Test func aGameBeingPreparedLeadsWithItsPreparationInsteadOfPlay() {
        let switching = Sample.game("switching", lastPlayed: Sample.day(3), installed: true, preparation: .building(nil))
        let features = Feature.pick(from: [switching], rooms: [], limit: 3)
        #expect(features.map(\.id) == [switching.id])
        #expect(features[0].action == .stop(isStoppable: true))
    }

    @Test func aRoomForAGameThePlayerLacksIsLeftOut() {
        let played = Sample.game("played", lastPlayed: Sample.day(2), installed: true)
        let room = Feature.OpenRoom(room: Sample.room(for: "missing"), host: "Robin")
        #expect(Feature.pick(from: [played], rooms: [room], limit: 5).map(\.id) == [played.id])
    }

    @Test func eachGameAppearsOnceAndTheLimitHolds() {
        let games = (1...8).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let features = Feature.pick(from: games, rooms: [], limit: HomeModel.featureLimit)
        #expect(features.count == HomeModel.featureLimit)
        #expect(Set(features.map(\.id)).count == features.count)
        #expect(features.map(\.id) == [8, 7, 6, 5, 4].map { TitleID("game-\($0)") })
    }

    @Test func continuePlayingLeavesOutTheGamesTheCardsShow() {
        let games = (1...8).map { Sample.game(TitleID("game-\($0)"), lastPlayed: Sample.day($0), installed: true) }
        let features = Feature.pick(from: games, rooms: [], limit: HomeModel.featureLimit)
        let rest = Feature.recentlyPlayed(games, besides: features, limit: HomeModel.continuePlayingLimit)
        #expect(rest.map(\.id) == [3, 2, 1].map { TitleID("game-\($0)") })
        #expect(Feature.recentlyPlayed(games, besides: features, limit: 2).count == 2)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct GameMainActionTests {
    @Test func aGameThatIsNotBeingPreparedPlaysOrInstalls() {
        #expect(Sample.game("a", installed: true).mainAction == .play)
        #expect(Sample.game("b").mainAction == .install)
    }

    @Test func aPreparationUnderWayTakesTheMainButtonAndPlayStaysInTheMenuOnly() {
        for preparation in [InstallState.Preparation.building(nil), .downloadable] {
            let updating = Sample.game("updating", installed: true, preparation: preparation)
            #expect(updating.mainAction == .stop(isStoppable: true))
            #expect(updating.mainAction.isEnabled)
            #expect(updating.canPlayWhilePreparing)
        }
        let first = Sample.game("first", preparation: .building(nil))
        #expect(first.mainAction == .stop(isStoppable: true))
        #expect(!first.canPlayWhilePreparing)
    }

    @Test func aBuildBeingLaidOutCantBeStopped() {
        let placing = Sample.game("placing", installed: true, preparation: .placing)
        #expect(placing.mainAction == .stop(isStoppable: false))
        #expect(!placing.mainAction.isEnabled)
    }

    @Test func aPreparationThatFailedLeavesTheMainButtonAsItWas() {
        let failed = InstallState.Preparation.failed(Reason(NSError(domain: "test", code: 1)))
        #expect(Sample.game("kept", installed: true, preparation: failed).mainAction == .play)
        #expect(Sample.game("never", preparation: failed).mainAction == .view)
    }

    @Test func stoppingAPreparationAsksFirstAndGivesTheMainButtonBack() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        await app.library.reload()
        let racers = FakeSamples.harborRacers.title
        let before = try #require(app.library.games.first { $0.id == racers })
        #expect(before.mainAction == .stop(isStoppable: true))

        app.confirmStop(racers)
        #expect(app.confirming == .stop(before))
        await app.library.stopPreparing(racers)
        await app.library.reload()
        #expect(try #require(app.library.games.first { $0.id == racers }).mainAction == .install)
        #expect(try #require(app.library.games.first { $0.id == FakeSamples.lanternValley.title }).mainAction == .play)
    }
}

private enum Sample {
    static func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 86_400) }

    static func game(_ title: TitleID, lastPlayed: Date? = nil, installed: Bool = false, awaitingFirstLaunch: Bool = false, fallback: Bool = false, preparation: InstallState.Preparation? = nil) -> Game {
        let entry = LibraryEntry(title: title, name: title.rawValue, host: "host", added: day(0))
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

    static func room(for title: TitleID) -> FriendRoom {
        let pass = RoomPass(room: RoomID("room-\(title.rawValue)"), ticket: Data([1]), title: title, gameName: title.rawValue, compatibility: RoomCompatibility(gameBuild: "b1"))
        return FriendRoom(host: "friend", pass: pass, phase: .playing, players: 1, capacity: 4, since: day(4))
    }
}
