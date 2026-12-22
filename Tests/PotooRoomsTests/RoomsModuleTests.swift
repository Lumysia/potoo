import BurrowCore
import BurrowFake
import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1))) struct RoomsModuleTests {
    static let build = RoomCompatibility(gameBuild: "lantern-1")
    static let spec = RoomSpec(title: "0100000000010000", gameName: "Lantern", compatibility: build, services: [.nex], capacity: 3)
    static let mira = SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "Mira", compatibility: build)

    @Test func friendsTakeSeatsAndTheirGamesMeetOnTheVirtualLAN() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        #expect(await host.server.isRunning())
        let hostOnline = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "Mira", compatibility: Self.build))
        let pass = try #require(room.pass)
        let guestOnline = try await guest.rooms.enter(.pass(pass), as: SeatRequest(userSlot: .primary, account: "00000000000000b2", name: "Ines", compatibility: Self.build))
        #expect(hostOnline.seat == 1)
        #expect(guestOnline.seat == 2)
        #expect(guestOnline.lan.address == LANAddress(10, 13, 0, 2))
        #expect(guestOnline.lan.server == LANAddress(10, 13, 255, 252))
        #expect(guestOnline.seats.seats.map(\.account) == ["00000000000000a1", "00000000000000b2"])
        try await eventually { await host.rooms.state(of: room.id)?.seats.version == guestOnline.seats.version }

        let hostGame = TestSession(hostOnline)
        let guestGame = TestSession(guestOnline)
        try await host.rooms.attach(hostGame, to: room.id)
        try await guest.rooms.attach(guestGame, to: room.id)

        await hostGame.port.send(Data("hello".utf8), from: 9000, to: LANEndpoint(hostOnline.lan.broadcast, 9000))
        await guestGame.port.send(Data("hi".utf8), from: 9001, to: LANEndpoint(hostOnline.lan.address, 9000))
        try await eventually { await guestGame.port.received.map(\.payload) == [Data("hello".utf8)] }
        try await eventually { await hostGame.port.received.map(\.payload) == [Data("hi".utf8)] }
        #expect(await guestGame.port.received.first?.from == LANEndpoint(LANAddress(10, 13, 0, 1), 9000))
        #expect(await hostGame.port.received.first?.from == LANEndpoint(LANAddress(10, 13, 0, 2), 9001))

        await guestGame.port.send(Data("nat".utf8), from: 9002, to: LANEndpoint(LANAddress(10, 13, 255, 253), FakeRoomServer.natCheckPort))
        try await eventually { await guestGame.port.received.contains { $0.payload == Data("nat".utf8) } }

        let toServer = await guestGame.port.open(from: 50000, to: LANEndpoint(LANAddress(10, 13, 255, 252), FakeRoomServer.gamePort))
        try await toServer.send(Data("login".utf8))
        try await eventually { await host.server.clients.count == 1 }
        let server = try #require(await host.server.clients.first)
        #expect(await server.receive() == Data("login".utf8))
        try await server.send(Data("ticket".utf8))
        #expect(await toServer.receive() == Data("ticket".utf8))

        await hostGame.port.listen(on: 7000)
        let toHost = await guestGame.port.open(from: 50001, to: LANEndpoint(hostOnline.lan.address, 7000))
        try await toHost.send(Data("knock".utf8))
        try await eventually { await hostGame.port.accepted.count == 1 }
        let accepted = try #require(await hostGame.port.accepted.first)
        #expect(accepted.from == LANEndpoint(guestOnline.lan.address, 50001))
        #expect(await accepted.stream.receive() == Data("knock".utf8))
        await toHost.finish()
        #expect(await accepted.stream.receive() == nil)

        try await eventually(seconds: 8) {
            guard let diagnostics = await host.rooms.diagnostics(of: room.id) else { return false }
            return diagnostics.entered && diagnostics.silentPairs(among: [1, 2]).isEmpty
        }
        try await eventually(seconds: 8) { await guest.rooms.diagnostics(of: room.id)?.silentPairs(among: [1, 2]).isEmpty == true }
        #expect(await host.rooms.diagnostics(of: room.id)?.links == [RoomDiagnostics.Link(seat: 2, route: .relay, latency: .milliseconds(80))])
        #expect(await guest.rooms.diagnostics(of: room.id)?.links == [RoomDiagnostics.Link(seat: 1, route: .direct, latency: .milliseconds(12))])
        #expect(await guest.rooms.diagnostics(of: room.id)?.matched == false)
        await host.server.match(["00000000000000a1", "00000000000000b2"])
        try await eventually(seconds: 8) { await guest.rooms.diagnostics(of: room.id)?.matched == true }
        #expect(await host.rooms.diagnostics(of: room.id)?.matched == true)

        guestGame.end()
        try await eventually { await host.rooms.state(of: room.id)?.seats.seats.count == 1 }
        #expect(await guest.rooms.state(of: room.id) == nil)
        await host.rooms.close(room.id)
        #expect(await !host.server.isRunning())
    }

    @Test func anInvitationToAGroupIsOneMessageInItsChat() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira", scenario: .sample)
        let group = try #require(await MainActor.run { host.burrow.burrow.friends.directory.myGroups.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)

        let sent = try await host.rooms.invite(.group(PotooInterface.GroupID(group.description)), to: room.id)
        let chat = await host.burrow.burrow.conversations.open(.group(group))
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.pass == sent.pass } }
        await #expect(throws: Reason.notFound) { try await host.rooms.invite(.group(PotooInterface.GroupID("not a group")), to: room.id) }
    }

    @Test func anInvitationSentInAChatCarriesThePassThatLetsTheFriendIn() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira", scenario: .sample)
        let guest = await Device(board, name: "Ines")
        let friend = try #require(await MainActor.run { host.burrow.burrow.friends.directory.friends.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "00000000000000a1", name: "Mira", compatibility: Self.build))

        let sent = try await host.rooms.invite(.person(PotooInterface.PersonID(friend.description)), to: room.id)
        #expect(sent.pass == room.pass)
        #expect(sent.expires > Date(timeIntervalSinceNow: 23 * 3600))
        let chat = await host.burrow.burrow.conversations.open(.pair(friend))
        try await eventually { await MainActor.run { !chat.messages.isEmpty } }
        let message = try #require(await MainActor.run { chat.messages.last })
        guard case .app(let payload) = message.content else {
            Issue.record("The invitation is an app message")
            return
        }
        let received = try RoomInvite.decoded(from: payload.bytes, version: payload.version)
        #expect(received.pass == sent.pass && received.state == sent.state)

        let online = try await guest.rooms.enter(.pass(received.pass), as: SeatRequest(userSlot: .primary, account: "00000000000000b2", name: "Ines", compatibility: Self.build))
        #expect(online.seat == 2)
    }

    @Test func theHostRefusesAMismatchAndCanKickAndBlock() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        var spec = Self.spec
        spec.services = []
        let room = try await host.rooms.open(spec, as: Self.mira)
        _ = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "a1", compatibility: Self.build))
        let pass = try #require(room.pass)
        let other = RoomCompatibility(gameBuild: "lantern-2")
        await #expect(throws: Reason.buildMismatch.with(["part": "game-version", "needed": "lantern-1"])) { try await guest.rooms.enter(.pass(pass), as: SeatRequest(userSlot: .primary, account: "b2", compatibility: other)) }

        let seated = try await guest.rooms.enter(.pass(pass), as: SeatRequest(userSlot: .primary, account: "b2", compatibility: Self.build))
        #expect(seated.lan.server == nil)
        #expect(await host.rooms.diagnostics(of: room.id)?.matched == nil)
        try await host.rooms.block(seat: seated.seat, in: room.id)
        try await eventually { await guest.rooms.state(of: room.id) == nil }
        #expect(await host.rooms.state(of: room.id)?.seats.seats.count == 1)
        await #expect(throws: Reason.roomNotAllowed) { try await guest.rooms.enter(.pass(pass), as: SeatRequest(userSlot: .primary, account: "b2", compatibility: Self.build)) }

        let renewed = try await host.rooms.renewTicket(of: room.id)
        #expect(renewed.ticket != pass.ticket)
        #expect(await host.rooms.availability(of: pass) == .unavailable(.roomNotAllowed))
        await host.rooms.close(room.id)
        #expect(await host.rooms.availability(of: renewed) == .available)
    }

    @Test func strangersMeetInAPublicRoomUnderTemporaryIdentitiesOnlyAfterTheHostSaysYes() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let late = await Device(board, name: "Oren")
        await #expect(throws: Reason.publicConsentRequired) { try await host.rooms.openPublic(Self.spec, as: Self.mira, consented: false) }
        let room = try await host.rooms.openPublic(Self.spec, as: Self.mira, consented: true)
        #expect(room.pass == nil)
        let hostOnline = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: "a1", compatibility: Self.build))

        let listing = try #require(await guest.rooms.publicRooms(title: Self.spec.title, gameBuild: Self.build.gameBuild).first)
        #expect(listing.details.gameName == "Lantern")
        let joining = Task { try await guest.rooms.enter(.publicRoom(listing, consented: true), as: SeatRequest(userSlot: .primary, account: "b2", compatibility: Self.build)) }
        try await eventually { await host.rooms.state(of: room.id)?.requests.count == 1 }
        let request = try #require(await host.rooms.state(of: room.id)?.requests.first)
        try await host.rooms.approve(request, in: room.id)
        let guestOnline = try await joining.value
        #expect(guestOnline.seat == 2)

        let people = Set(guestOnline.seats.seats.map(\.person.rawValue))
        let devices = Set(guestOnline.seats.seats.map(\.device.rawValue))
        for real in [host.me, guest.me] {
            #expect(!people.contains(real.person.description), "no seat names a real person")
            #expect(!devices.contains(real.device.description), "no seat names a real device")
        }
        #expect(hostOnline.seats.seats.first?.person == room.host)

        let lateListing = try #require(await late.rooms.publicRooms(title: Self.spec.title, gameBuild: Self.build.gameBuild).first)
        let refused = Task { try await late.rooms.enter(.publicRoom(lateListing, consented: true), as: SeatRequest(userSlot: .primary, account: "c3", compatibility: Self.build)) }
        try await eventually { await host.rooms.state(of: room.id)?.requests.count == 1 }
        try await host.rooms.deny(try #require(await host.rooms.state(of: room.id)?.requests.first), in: room.id)
        await #expect(throws: Reason.roomNotAllowed) { try await refused.value }

        await late.rooms.hide(lateListing)
        #expect(await late.rooms.publicRooms(title: Self.spec.title, gameBuild: Self.build.gameBuild).isEmpty)
        await host.rooms.close(room.id)
    }

    @Test func aDeviceHostsOneRoomAtATimeAndNamesTheOneThatIsOpen() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let first = try await host.rooms.open(Self.spec, as: Self.mira)
        let taken = Reason.hostingRoom.with(["room": first.id.rawValue])
        await #expect(throws: taken) { try await host.rooms.open(Self.spec, as: Self.mira) }
        await #expect(throws: taken) { try await host.rooms.openPublic(Self.spec, as: Self.mira, consented: true) }
        #expect(board.rooms.withLock { $0.count } == 1, "a refused room is never opened in Burrow")
        #expect(await host.rooms.hosted()?.id == first.id)

        await host.rooms.close(first.id)
        #expect(await host.rooms.hosted() == nil)
        let second = try await host.rooms.open(Self.spec, as: Self.mira)
        #expect(await host.server.configuration?.room == second.id)
        await host.rooms.close(second.id)
    }

    @Test func aPlayersRecordIsStoredByItsOwnDeviceAndTheNextHostsServerHasIt() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let records = RoomsModule.gameRecords
        try await host.burrow.burrow.data.register([records])
        try await guest.burrow.burrow.data.register([records])
        let (mira, ines) = ("00000000000000a1", "00000000000000b2")
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await host.rooms.enter(.hosting(room.id), as: SeatRequest(userSlot: .primary, account: mira, name: "Mira", compatibility: Self.build))
        _ = try await guest.rooms.enter(.pass(try #require(room.pass)), as: SeatRequest(userSlot: .primary, account: ines, name: "Ines", compatibility: Self.build))

        await host.server.change(KeptRecord(account: mira, key: "board/rank", value: Data([15])))
        await host.server.change(KeptRecord(account: ines, key: "board/rank", value: Data([17])))
        await host.server.change(KeptRecord(account: "00000000000000c3", key: "board/rank", value: Data([9])))
        try await eventually { try! await guest.burrow.burrow.data.values(in: records).values.map(\.value) == [Data([17])] }
        let hosts = try await host.burrow.burrow.data.values(in: records)
        #expect(hosts.values.map(\.account) == [mira])
        #expect(hosts.values.first?.title == Self.spec.title)
        await host.rooms.close(room.id)

        let friend = await guest.burrow.requestFriendship(from: Profile(name: "Mira"))
        try await guest.burrow.burrow.friends.accept(friend)
        try await guest.burrow.share(hosts, in: records, from: friend)
        let other = GameRecord(title: "0100000000020000", account: mira, key: "board/rank", value: Data([1]))
        try await guest.burrow.burrow.data.set(other, for: other.recordKey, in: records)
        _ = try await guest.rooms.open(Self.spec, as: SeatRequest(userSlot: .primary, account: ines, name: "Ines", compatibility: Self.build))
        #expect(Set(await guest.server.held) == [KeptRecord(account: ines, key: "board/rank", value: Data([17])), KeptRecord(account: mira, key: "board/rank", value: Data([15]))])

        await guest.server.change(KeptRecord(account: ines, key: "board/rank", value: nil))
        try await eventually { try! await guest.burrow.burrow.data.values(in: records).values.map(\.title) == ["0100000000020000"] }
    }

    @Test func aGuestBringsItsOwnRecordsToAHostWhoHasNone() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let records = RoomsModule.gameRecords
        try await host.burrow.burrow.data.register([records])
        try await guest.burrow.burrow.data.register([records])
        let ines = "00000000000000b2"
        for record in [GameRecord(title: Self.spec.title, account: ines, key: "board/rank", value: Data([17])), GameRecord(title: Self.spec.title, account: "00000000000000a1", key: "board/rank", value: Data([99]))] {
            try await guest.burrow.burrow.data.set(record, for: record.recordKey, in: records)
        }
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await guest.rooms.enter(.pass(try #require(room.pass)), as: SeatRequest(userSlot: .primary, account: ines, name: "Ines", compatibility: Self.build))
        try await eventually { await host.server.held == [KeptRecord(account: ines, key: "board/rank", value: Data([17]))] }
    }

    @Test func aHostedRoomFreesTheRoomServerHoweverItEnds() async throws {
        let host = await Device(Switchboard(), name: "Mira")
        let closed = try await host.rooms.open(Self.spec, as: Self.mira)
        await host.rooms.close(closed.id)
        #expect(await !host.server.isRunning())

        let left = try await host.rooms.open(Self.spec, as: Self.mira)
        await host.rooms.leave(left.id)
        #expect(await !host.server.isRunning())

        let dropped = try await host.rooms.open(Self.spec, as: Self.mira)
        await host.rooms.drop(dropped.id)
        #expect(await !host.server.isRunning())
        #expect(await host.rooms.joined().isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func theHostLogsWhatItsServerWritesWhileTheRoomIsOpen() async throws {
        let server = FakeRoomServer()
        let (lines, written) = AsyncStream.makeStream(of: String.self)
        let device = await Device(Switchboard(), name: "Mira")
        let rooms = RoomsModule(server: server, serverLog: { written.yield($0) })
        await rooms.connect(device.parts(on: Switchboard()))
        let room = try await rooms.open(Self.spec, as: Self.mira)

        await server.log("search creates gathering 1")
        var heard = lines.makeAsyncIterator()
        #expect(await heard.next() == "search creates gathering 1")
        await rooms.close(room.id)
    }

    @Test func aRoomThatCouldNotOpenLeavesNothingInTheWay() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        try await host.server.start(RoomServerConfiguration(room: "another-room", title: Self.spec.title, services: Self.spec.services))
        await #expect(throws: Reason.busy) { try await host.rooms.open(Self.spec, as: Self.mira) }
        #expect(await host.rooms.joined().isEmpty)

        await host.server.stop()
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        #expect(await host.rooms.hosted()?.id == room.id)
        await host.rooms.close(room.id)
    }

    @Test func aHostThatStartsAgainClosesTheInvitationsItsRoomLeftOpen() async throws {
        let board = Switchboard()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sent-invites-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let host = await Device(board, name: "Mira", scenario: .sample, sentInvites: file)
        let friend = try #require(await MainActor.run { host.burrow.burrow.friends.directory.friends.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await host.rooms.invite(.person(PotooInterface.PersonID(friend.description)), to: room.id)
        let chat = await host.burrow.burrow.conversations.open(.pair(friend))
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.state == .open(players: 1, capacity: Self.spec.capacity) } }

        let startedAgain = RoomsModule(server: FakeRoomServer(), sentInvites: file)
        await startedAgain.connect(await host.parts(on: board))
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.state == .closed } }
        try await eventually { !FileManager.default.fileExists(atPath: file.path) }
    }

    @Test func aRoomItsHostClosesLeavesNoInvitationToCloseLater() async throws {
        let board = Switchboard()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sent-invites-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let host = await Device(board, name: "Mira", scenario: .sample, sentInvites: file)
        let friend = try #require(await MainActor.run { host.burrow.burrow.friends.directory.friends.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await host.rooms.invite(.person(PotooInterface.PersonID(friend.description)), to: room.id)
        #expect(FileManager.default.fileExists(atPath: file.path))
        let chat = await host.burrow.burrow.conversations.open(.pair(friend))

        await host.rooms.close(room.id)
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.state == .closed } }
        try await eventually { !FileManager.default.fileExists(atPath: file.path) }
    }

    private static func invite(in message: Message?) -> RoomInvite? {
        guard case .app(let payload)? = message?.content else { return nil }
        return try? RoomInvite.decoded(from: payload.bytes, version: payload.version)
    }

    @Test func roomsWaitForABurrow() async {
        let rooms = RoomsModule(server: FakeRoomServer())
        await #expect(throws: Reason.noOnlineIdentity) { try await rooms.open(Self.spec, as: Self.mira) }
        #expect(await rooms.friendRooms(title: nil).isEmpty)
        #expect(await !rooms.server.isRunning())
    }

    @Test func framesAndDatagramsRoundTrip() throws {
        let frames: [RoomFrame] = [
            .notice(.heard(seat: 2, from: [1: 4], matched: [1, 2])),
            .open(stream: 7, to: LANEndpoint(LANAddress(10, 13, 255, 252), 443), fromPort: 50000),
            .data(stream: 7, fromOpener: false, Data([1, 2, 3])),
            .finish(stream: 7, fromOpener: true),
            .close(stream: 9, fromOpener: false),
        ]
        for frame in frames { #expect(RoomFrame(try frame.bytes) == frame) }
        let datagram = RoomDatagram(toPort: 9000, fromPort: 9001, broadcast: true, payload: Data("x".utf8))
        #expect(RoomDatagram(datagram.bytes) == datagram)
        #expect(RoomAddresses.seat(of: RoomAddresses.address(of: 3)) == 3)
        #expect(RoomAddresses.seat(of: RoomAddresses.server) == nil)
    }
}

struct Device {
    let burrow: FakeBurrow
    let me: PeerDevice
    let server = FakeRoomServer()
    let rooms: RoomsModule

    @MainActor init(_ board: Switchboard, name: String, scenario: BurrowFake.FakeScenario? = nil, sentInvites: URL? = nil) async {
        burrow = FakeBurrow(scenario ?? .fresh(name))
        me = PeerDevice(person: burrow.me, device: burrow.thisDevice)
        rooms = RoomsModule(server: server, sentInvites: sentInvites)
        await rooms.connect(parts(on: board))
    }

    @MainActor func parts(on board: Switchboard, as device: PeerDevice? = nil) -> RoomsModule.Parts {
        let device = device ?? me
        return .init(live: board.live(for: device), conversations: burrow.burrow.conversations, data: burrow.burrow.data, directory: burrow.burrow.friends.directory, me: device, events: burrow.burrow.events)
    }
}

final class TestSession: EngineSession {
    let id = SessionID.random()
    let port: FakeLANPort
    private let log = ReplayLog<EngineEvent>()

    init(_ online: OnlineParameters) {
        port = FakeLANPort(plan: online.lan)
        log.append(.started(Date()))
    }

    func events() -> AsyncStream<EngineEvent> { log.stream() }
    func overlayRequests() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    func lan() async -> (any LANPort)? { port }
    func send(_ command: EngineCommand) async throws(Reason) {}
    func liveSettings() async -> Set<SettingID> { [] }
    func valueSearch() async -> (any ValueSearch)? { nil }

    func end() {
        log.append(.ended(.exited, Date()))
        log.finish()
    }
}

func eventually(seconds: Double = 3, _ condition: () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("condition not met in \(seconds) s")
}
