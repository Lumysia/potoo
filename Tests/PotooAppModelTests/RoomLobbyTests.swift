import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct RoomLobbyTests {
    let host = Seat(number: 1, person: "host", device: "d1", userSlot: .primary, account: "00000000000000a1", name: "Wren")
    let guest = Seat(number: 2, person: "guest", device: "d2", userSlot: .primary, account: "00000000000000b2", name: "Juniper")

    func room(_ seats: [Seat], isHost: Bool = true, playing: Set<Int> = [1, 2]) -> RoomState {
        RoomState(
            id: "room-1", host: "host", title: "0100000000010000", gameName: "Lantern Valley", compatibility: RoomCompatibility(gameBuild: "b1"), capacity: isHost ? 4 : nil,
            kind: .friends, seats: SeatTable(room: "room-1", version: 1, seats: seats), seat: isHost ? 1 : 2, playing: playing, hosting: isHost ? RoomState.Hosting(access: .allFriends) : nil
        )
    }

    func checks(entered: Bool = true, matched: Bool? = nil, flows: [RoomDiagnostics.Flow] = [], links: [RoomDiagnostics.Link] = []) -> RoomDiagnostics {
        RoomDiagnostics(room: "room-1", seatsVersion: 1, entered: entered, matched: matched, flows: flows, links: links)
    }

    func session(in room: RoomRef?) -> ActiveSession {
        ActiveSession(id: "s1", title: "0100000000010000", started: .now, room: room)
    }

    @Test func aHostAloneWaitsForPlayersAndCanStartWithTheRestOfTheSeatsOpen() {
        let lobby = RoomLobby(state: room([host]), diagnostics: checks(), session: nil)
        #expect(lobby.status == .waitingForPlayers)
        #expect(lobby.start == .ready)
        #expect(lobby.players == 1)
        #expect(lobby.places.map(\.id) == ["seat-1", "open-0", "open-1", "open-2"])
    }

    @Test func aSeatCarriesHowThisDeviceReachesIt() {
        let link = RoomDiagnostics.Link(seat: 2, route: .relay, latency: .milliseconds(80))
        let lobby = RoomLobby(state: room([host, guest]), diagnostics: checks(links: [link]), session: nil)
        #expect(lobby.status == .ready(players: 2))
        #expect(lobby.places.prefix(2) == [.taken(host, link: nil), .taken(guest, link: link)])
    }

    @Test func startWaitsUntilTheHostIsInItsRoom() {
        #expect(RoomLobby(state: room([host]), diagnostics: checks(entered: false), session: nil).start == .notYet(.connecting))
        #expect(RoomLobby(state: room([host]), diagnostics: nil, session: nil).status == .connecting)
    }

    @Test func anotherGameRunningKeepsStartBackAndThisRoomsGameHidesIt() {
        #expect(RoomLobby(state: room([host]), diagnostics: checks(), session: session(in: nil)).start == .notYet(.otherGame))
        let playing = RoomLobby(state: room([host]), diagnostics: checks(), session: session(in: "room-1"))
        #expect(playing.start == .running)
        #expect(playing.status == .playing(players: 1))
    }

    @Test func aGuestStartsItsOwnGameLikeTheHost() {
        let lobby = RoomLobby(state: room([host, guest], isHost: false), diagnostics: checks(), session: nil)
        #expect(lobby.start == .ready)
        #expect(lobby.capacity == nil)
        #expect(lobby.places.count == 2)
        #expect(RoomLobby(state: room([host, guest], isHost: false), diagnostics: checks(), session: session(in: "room-1")).start == .running)
    }

    @Test func someoneWhoOnlySitsInTheRoomIsNotWaitedFor() {
        let lobby = RoomLobby(state: room([host, guest], playing: [1]), diagnostics: checks(), session: session(in: "room-1"))
        #expect(lobby.status == .playing(players: 1))
        #expect(lobby.players == 2)
    }

    @Test func whileTheGameRunsTheLineNamesWhoIsNotHeardYetThenTheSession() {
        let both = [RoomDiagnostics.Flow(from: 1, to: 2, packets: 3), RoomDiagnostics.Flow(from: 2, to: 1, packets: 4)]
        let silent = RoomLobby(state: room([host, guest]), diagnostics: checks(matched: false, flows: [both[0]]), session: session(in: "room-1"))
        #expect(silent.status == .reaching(["Juniper"]))
        #expect(silent.status.isSettling)
        let finding = RoomLobby(state: room([host, guest]), diagnostics: checks(matched: false, flows: both), session: session(in: "room-1"))
        #expect(finding.status == .findingSession)
        let playing = RoomLobby(state: room([host, guest]), diagnostics: checks(matched: true, flows: both), session: session(in: "room-1"))
        #expect(playing.status == .playing(players: 2))
        #expect(!playing.status.isSettling)
    }

    @Test func silenceBeforeTheGameStartsIsNotAProblem() {
        let lobby = RoomLobby(state: room([host, guest]), diagnostics: checks(matched: false), session: nil)
        #expect(lobby.status == .ready(players: 2))
    }

    @Test func theHostInvitesAFriendOnceAndTheLobbyFollowsTheGame() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        await play.play(FakeSamples.lanternValley.title)
        let id = try #require(await play.openRoom(access: .allFriends, capacity: 4))
        let model = play.room(id)
        await model.reload()
        #expect(model.lobby?.start == .ready)
        #expect(model.lobby?.places.count == 4)

        let friend = InviteChat.person(FakeScenario.friend)
        #expect(model.canInvite(friend))
        await model.invite(friend)
        #expect(model.failure == nil)
        #expect(model.invited == [friend])
        #expect(!model.canInvite(friend))
        let group = InviteChat.group("lobby")
        #expect(model.canInvite(group))
        await model.invite(group)
        #expect(model.invited == [friend, group] && !model.canInvite(group))
        #expect(!model.isInRoom(friend) && !model.isInRoom(group))
        let host = try #require(model.state?.seats.seats.first?.person)
        #expect(model.isInRoom(.person(host)))

        await play.start(in: id)
        await model.reload()
        #expect(model.lobby?.start == .running)

        let other = InviteChat.group("others")
        #expect(model.canInvite(other))
        await services.rooms.close(id)
        await model.reload()
        #expect(model.state?.isClosed == true && !model.canInvite(other))
    }
}
