import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct NowPlayingTests {
    let lantern = FakeSamples.lanternValley
    let started = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aGamePlayedAloneIsPlayingSinceItStartedInNoRoom() throws {
        let now = try #require(NowPlaying.make(session: session(), room: nil))
        #expect(now.title == lantern.title)
        #expect(now.since == started)
        #expect(now.isRunning)
        #expect(now.room == nil)
    }

    @Test func aGameInARoomCountsEveryoneAndListsTheOthersInSeatOrder() throws {
        let state = room(seats: [seat(3, "carol"), seat(1, "me"), seat(2, "bob")], capacity: 4, mine: 1)
        let now = try #require(NowPlaying.make(session: session(in: state.id), room: state))
        let room = try #require(now.room)
        #expect(room.players == 3)
        #expect(room.capacity == 4)
        #expect(room.others.map(\.person) == ["bob", "carol"])
        #expect(now.isRunning)
    }

    @Test func aRoomWithOnlyThisDeviceIsJustYou() throws {
        let state = room(seats: [seat(1, "me")], capacity: 4, mine: 1)
        let room = try #require(NowPlaying.make(session: session(in: state.id), room: state)?.room)
        #expect(room.players == 1)
        #expect(room.others.isEmpty)
    }

    @Test func anotherDeviceOfTheSamePersonIsAnotherPlayer() throws {
        let state = room(seats: [seat(1, "me"), seat(2, "me")], capacity: 2, mine: 2)
        let room = try #require(NowPlaying.make(session: session(in: state.id), room: state)?.room)
        #expect(room.players == 2)
        #expect(room.others.map(\.number) == [1])
    }

    @Test func aRoomJoinedWithoutKnowingItsSizeCountsWhoIsIn() throws {
        let state = room(seats: [seat(1, "host"), seat(2, "me")], capacity: nil, isHost: false, mine: 2)
        let room = try #require(NowPlaying.make(session: session(in: state.id), room: state)?.room)
        #expect(room.capacity == nil)
        #expect(room.players == 2)
    }

    @Test func aHostNotSeatedYetIsStillInTheRoom() throws {
        let state = room(seats: [], capacity: 4, mine: nil)
        let room = try #require(NowPlaying.make(session: nil, room: state)?.room)
        #expect(room.players == 1)
        #expect(room.others.isEmpty)
    }

    @Test func nothingRunningAndNoRoomIsNothing() {
        #expect(NowPlaying.make(session: nil, room: nil) == nil)
    }

    @Test func aHostedRoomWaitingWithNoGameRunningStillCounts() throws {
        let state = room(seats: [seat(1, "me"), seat(2, "bob")], capacity: 4, mine: 1)
        let now = try #require(NowPlaying.make(session: nil, room: state))
        #expect(!now.isRunning)
        #expect(now.title == lantern.title)
        #expect(now.room?.players == 2)
    }

    @Test func aClosedRoomOrAnotherRoomIsLeftOut() {
        let closed = room(seats: [seat(1, "me")], capacity: 4, isClosed: true, mine: 1)
        #expect(NowPlaying.make(session: nil, room: closed) == nil)
        #expect(NowPlaying.make(session: session(in: closed.id), room: closed)?.room == nil)
        let other = room(seats: [seat(1, "me")], capacity: 4, mine: 1)
        #expect(NowPlaying.make(session: session(in: "elsewhere"), room: other)?.room == nil)
        let joined = room(seats: [seat(1, "me")], capacity: 4, isHost: false, mine: 1)
        #expect(NowPlaying.make(session: nil, room: joined)?.room?.isHost == false)
    }

    @Test func homeLeadsWithWhatRunsAndItsButtonGoesBackToIt() throws {
        let recent = HomeSample.game("recent", lastPlayed: started)
        let running = HomeSample.game("running")
        let now = NowPlaying(title: running.id, since: started, room: nil)
        let features = Feature.pick(from: [recent, running], now: now, limit: 5)
        #expect(features.map(\.id) == [running.id, recent.id])
        #expect(features[0].reason == .now(now))
        #expect(features[0].action == .bringForward)
        #expect(features[1].action == .play)

        let waiting = NowPlaying(title: running.id, since: nil, room: .init(id: "room", host: "host", gameName: "Game", isHost: true, capacity: 4, others: []))
        #expect(Feature.pick(from: [recent, running], now: waiting, limit: 5)[0].action == .showRoom("room"))
    }

    @Test func aGamesButtonSaysItStartsThenGoesBackToIt() throws {
        let game = HomeSample.game("running")
        var session = ActiveSession(id: "session", title: game.id, started: started)
        let starting = try #require(NowPlaying.make(session: session, room: nil))
        #expect(game.mainAction(now: starting) == .starting)
        #expect(!game.mainAction(now: starting).isEnabled)
        #expect(Feature.pick(from: [game], now: starting, limit: 5)[0].action == .starting)

        session.playable = started.addingTimeInterval(6)
        let running = try #require(NowPlaying.make(session: session, room: nil))
        #expect(game.mainAction(now: running) == .bringForward)
        #expect(HomeSample.game("other").mainAction(now: running) == .play)
    }

    @Test func aStartedGameIsNoLongerOfferedOnceItsLaunchReturns() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        await play.play(lantern.title)
        await play.playOffline()
        #expect(play.now?.title == lantern.title)
        #expect(play.now?.isRunning == true)
    }

    @Test func playingFollowsTheSessionFromStartToEnd() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        let following = Task { await play.followNow() }
        defer { following.cancel() }
        #expect(play.now == nil)

        await play.play(lantern.title)
        await play.playOffline()
        try await eventually { play.now?.isRunning == true }
        #expect(play.now?.title == lantern.title)
        #expect(play.now?.room == nil)

        await play.quit()
        try await eventually { play.now == nil }
    }

    @Test func aHostedRoomShowsBeforeAndWhileItsGameRuns() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        let following = Task { await play.followNow() }
        defer { following.cancel() }
        await play.play(lantern.title)
        let id = try #require(await play.openRoom(access: .allFriends, capacity: 4))
        try await eventually { play.now?.room?.id == id }
        #expect(play.now?.isRunning == false)
        #expect(play.now?.room?.players == 1)

        await play.start(in: id)
        try await eventually { play.now?.isRunning == true }
        #expect(play.now?.room?.id == id)
        #expect(play.now?.room?.others.isEmpty == true)

        play.closePanel()
        await play.showRoom(id)
        #expect(play.panel?.opening == .room(id))

        await play.room(id).leave()
        await play.quit()
        try await eventually { play.now == nil }
    }

    @Test func goingBackToTheGameReachesTheRunningSessionAndSaysWhenNoneRuns() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        await play.bringForward()
        #expect(play.failure == .sessionEnded)
        play.failure = nil

        await play.play(lantern.title)
        await play.playOffline()
        await play.bringForward()
        #expect(play.failure == nil)
    }

    private func session(in room: RoomRef? = nil) -> ActiveSession {
        ActiveSession(id: "session", title: lantern.title, started: started, room: room)
    }

    private func seat(_ number: Int, _ person: PersonRef) -> Seat {
        Seat(number: number, person: person, device: DeviceRef("device-\(number)"), userSlot: UserSlot(rawValue: 1)!, account: "account-\(number)", name: person.rawValue)
    }

    private func room(seats: [Seat], capacity: Int?, isHost: Bool = true, isClosed: Bool = false, mine: Int?) -> RoomState {
        RoomState(
            id: "room", host: "me", title: lantern.title, gameName: lantern.name.resolved(), compatibility: RoomCompatibility(gameBuild: "b1"), capacity: capacity, kind: .friends,
            seats: SeatTable(room: "room", version: 1, seats: seats), seat: mine, isClosed: isClosed, hosting: isHost ? RoomState.Hosting(access: .allFriends) : nil
        )
    }
}

private enum HomeSample {
    static func game(_ title: TitleID, lastPlayed: Date? = nil) -> Game {
        let entry = LibraryEntry(title: title, name: LocalizedText(["en": title.rawValue]), host: "host", added: Date(timeIntervalSince1970: 0))
        let records = lastPlayed.map { [PlayRecord(session: SessionID("s-\(title.rawValue)"), title: title, device: "device", gameBuild: "b1", started: $0, playable: $0, ended: $0, outcome: .exited)] } ?? []
        let artifact = ArtifactManifest(engine: "made-up", engineCommit: "c1", title: title, gameBuild: "b1", buildKey: Digest("sha256:current"), chunks: [])
        let build = InstalledBuild(request: "current", artifact: artifact, files: [:], folder: URL(filePath: "/nowhere"))
        return Game(item: LibraryItem(entry: entry), install: InstallState(title: title, current: build), records: records, cover: nil)
    }
}
