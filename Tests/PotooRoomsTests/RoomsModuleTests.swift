import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1))) struct RoomsModuleTests {
    static let build = RoomCompatibility(gameBuild: "lantern-1")
    static let spec = RoomSpec(title: "0100000000010000", gameName: "Lantern", compatibility: build, services: [.nex], capacity: 3)
    static let mira = SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000a1", name: "Mira", compatibility: build)

    @Test func friendsTakeSeatsAndTheirGamesMeetOnTheVirtualLAN() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        #expect(await host.server.isRunning())
        let hostOnline = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)
        let pass = try #require(room.hosting?.pass)
        let guestOnline = try await guest.rooms.sit(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Ines", compatibility: Self.build))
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
        _ = await hostGame.port.open(from: 50002, to: LANEndpoint(LANAddress(10, 13, 255, 252), FakeRoomServer.gamePort))
        try await eventually { await host.server.callers == [LANEndpoint(guestOnline.lan.address, 50000), LANEndpoint(hostOnline.lan.address, 50002)] }

        await hostGame.port.listen(on: 7000)
        let toHost = await guestGame.port.open(from: 50001, to: LANEndpoint(hostOnline.lan.address, 7000))
        try await toHost.send(Data("knock".utf8))
        try await eventually { await hostGame.port.accepted.count == 1 }
        let accepted = try #require(await hostGame.port.accepted.first)
        #expect(accepted.from == LANEndpoint(guestOnline.lan.address, 50001))
        #expect(await accepted.stream.receive() == Data("knock".utf8))
        await toHost.finish()
        #expect(await accepted.stream.receive() == nil)

        try await eventually {
            guard let diagnostics = await host.rooms.diagnostics(of: room.id) else { return false }
            return diagnostics.entered && diagnostics.silentPairs(among: [1, 2]).isEmpty
        }
        try await eventually { await guest.rooms.diagnostics(of: room.id)?.silentPairs(among: [1, 2]).isEmpty == true }
        #expect(await host.rooms.diagnostics(of: room.id)?.links == [RoomDiagnostics.Link(seat: 2, route: .relay, latency: .milliseconds(80))])
        #expect(await guest.rooms.diagnostics(of: room.id)?.links == [RoomDiagnostics.Link(seat: 1, route: .direct, latency: .milliseconds(12))])
        #expect(await guest.rooms.diagnostics(of: room.id)?.matched == false)
        await host.server.match(["00000000000000a1", "00000000000000b2"])
        try await eventually { await guest.rooms.diagnostics(of: room.id)?.matched == true }
        #expect(await host.rooms.diagnostics(of: room.id)?.matched == true)
        await host.server.match(players: [])
        try await eventually { await guest.rooms.diagnostics(of: room.id)?.matched == false }
        await host.server.match(players: [.address(hostOnline.lan.address), .address(guestOnline.lan.address)])
        try await eventually { await guest.rooms.diagnostics(of: room.id)?.matched == true }

        guestGame.end()
        try await eventually { await host.rooms.state(of: room.id)?.playing == [1] }
        #expect(await guest.rooms.state(of: room.id)?.seat == 2)
        await guest.rooms.leave(room.id)
        try await eventually { await host.rooms.state(of: room.id)?.seats.seats.count == 1 }
        #expect(await guest.rooms.state(of: room.id) == nil)
        await host.rooms.close(room.id)
        #expect(await !host.server.isRunning())
    }

    @Test func onlySeatedDevicesAskForTheRoomsVoice() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        await #expect(throws: Reason.roomClosed) { try await guest.rooms.voiceLine(in: room.id) }
        let pass = try #require(room.hosting?.pass)
        _ = try await guest.rooms.sit(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Ines", compatibility: Self.build))
        for seated in [host, guest] {
            _ = try await seated.rooms.voiceLine(in: room.id)
        }
    }

    @Test func anInvitationToAGroupIsOneMessageInItsChat() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira", scenario: .sample)
        let group = try #require(await MainActor.run { host.burrow.burrow.friends.directory.myGroups.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)

        let sent = try await host.rooms.invite(.group(GroupRef(group)), to: room.id)
        let chat = await host.burrow.burrow.conversations.open(.group(group))
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.pass == sent.pass } }
        await #expect(throws: Reason.notFound) { try await host.rooms.invite(.group(GroupRef("not a group")), to: room.id) }
    }

    @Test func anInvitationSentInAChatCarriesThePassThatLetsTheFriendIn() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira", scenario: .sample)
        let guest = await Device(board, name: "Ines")
        let friend = try #require(await MainActor.run { host.burrow.burrow.friends.directory.friends.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)

        let sent = try await host.rooms.invite(.person(PersonRef(friend)), to: room.id)
        #expect(sent.pass == room.hosting?.pass)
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

        let online = try await guest.rooms.sit(.pass(received.pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Ines", compatibility: Self.build))
        #expect(online.seat == 2)
    }

    @Test func theHostRefusesAMismatchAndCanKickAndBlock() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        var spec = Self.spec
        spec.services = []
        let room = try await host.rooms.open(spec, as: Self.mira)
        _ = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)
        let pass = try #require(room.hosting?.pass)
        let other = RoomCompatibility(gameBuild: "lantern-2")
        await #expect(throws: Reason.buildMismatch.with(["part": "game-version", "needed": "lantern-1"])) { try await guest.rooms.enter(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Guest", compatibility: other)) }

        let seated = try await guest.rooms.sit(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Guest", compatibility: Self.build))
        #expect(seated.lan.server == nil)
        #expect(await host.rooms.diagnostics(of: room.id)?.matched == nil)
        try await host.rooms.block(seat: seated.seat, in: room.id)
        try await eventually { await guest.rooms.state(of: room.id) == nil }
        #expect(await host.rooms.state(of: room.id)?.seats.seats.count == 1)
        await #expect(throws: Reason.roomNotAllowed) { try await guest.rooms.enter(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Guest", compatibility: Self.build)) }

        let renewed = try await host.rooms.renewTicket(of: room.id)
        #expect(renewed.ticket != pass.ticket)
        #expect(await host.rooms.availability(of: pass) == .unavailable(.roomNotAllowed))
        await host.rooms.close(room.id)
        #expect(await host.rooms.availability(of: renewed) == .available)
    }

    @Test func aGuestsBlockFollowsThePersonNotTheSeat() async throws {
        let board = Switchboard()
        var spec = Self.spec
        spec.services = []
        spec.capacity = 4
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines"), blocked = await Device(board, name: "Kai"), next = await Device(board, name: "Noor")
        let room = try await host.rooms.open(spec, as: Self.mira)
        let hostOnline = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)
        let pass = try #require(room.hosting?.pass)
        func enter(_ device: Device, _ name: String) async throws -> TestSession {
            let session = TestSession(try await device.rooms.sit(.pass(pass), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: try #require(Device.accounts[name]), name: "Guest", compatibility: Self.build)))
            try await device.rooms.attach(session, to: room.id)
            return session
        }
        let guestGame = try await enter(guest, "Ines")
        let blockedGame = try await enter(blocked, "Kai")
        try await eventually { await guest.rooms.state(of: room.id)?.seats.seats.count == 3 }
        try await guest.rooms.block(seat: 3, in: room.id)
        blockedGame.end()
        await blocked.rooms.leave(room.id)
        try await eventually { await guest.rooms.state(of: room.id)?.seats.seats.count == 2 }

        let nextGame = try await enter(next, "Noor")
        try await eventually { await guest.rooms.state(of: room.id)?.seats.seat(3)?.person.rawValue == next.me.person.description }
        await nextGame.port.send(Data("hello".utf8), from: 9000, to: LANEndpoint(hostOnline.lan.broadcast, 9000))
        try await eventually { await guestGame.port.received.map(\.payload) == [Data("hello".utf8)] }

        let backGame = try await enter(blocked, "Kai")
        try await eventually { await guest.rooms.state(of: room.id)?.seats.seat(4) != nil }
        await backGame.port.send(Data("me again".utf8), from: 9000, to: LANEndpoint(hostOnline.lan.broadcast, 9000))
        await nextGame.port.send(Data("bye".utf8), from: 9000, to: LANEndpoint(hostOnline.lan.broadcast, 9000))
        try await eventually { await guestGame.port.received.map(\.payload) == [Data("hello".utf8), Data("bye".utf8)] }
        await host.rooms.close(room.id)
    }

    @Test func strangersMeetInAPublicRoomUnderTemporaryIdentitiesOnlyAfterTheHostSaysYes() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira")
        let guest = await Device(board, name: "Ines")
        let late = await Device(board, name: "Oren")
        await #expect(throws: Reason.publicConsentRequired) { try await host.rooms.openPublic(Self.spec, as: Self.mira, consented: false) }
        let room = try await host.rooms.openPublic(Self.spec, as: Self.mira, consented: true)
        #expect(room.hosting?.pass == nil)
        let hostOnline = try await host.rooms.online(in: room.id, with: RoomsModuleTests.build)

        let listing = try #require(await guest.rooms.publicRooms(title: Self.spec.title, compatibility: Self.build).first)
        #expect(listing.details.gameName == "Lantern")
        #expect(listing.details.openSeats == Self.spec.capacity - 1)
        let joining = Task { try await guest.rooms.sit(.publicRoom(listing, consented: true), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "00000000000000b2", name: "Guest", compatibility: Self.build)) }
        try await eventually { await host.rooms.state(of: room.id)?.hosting?.requests.count == 1 }
        let request = try #require(await host.rooms.state(of: room.id)?.hosting?.requests.first)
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

        let lateListing = try #require(await late.rooms.publicRooms(title: Self.spec.title, compatibility: Self.build).first)
        #expect(lateListing.details.openSeats == Self.spec.capacity - 2)
        let refused = Task { try await late.rooms.enter(.publicRoom(lateListing, consented: true), as: SeatRequest(title: "0100000000010000", userSlot: .primary, account: "c3", name: "Guest", compatibility: Self.build)) }
        try await eventually { await host.rooms.state(of: room.id)?.hosting?.requests.count == 1 }
        try await host.rooms.deny(try #require(await host.rooms.state(of: room.id)?.hosting?.requests.first), in: room.id)
        await #expect(throws: Reason.roomNotAllowed) { try await refused.value }

        await late.rooms.hide(lateListing)
        #expect(await late.rooms.publicRooms(title: Self.spec.title, compatibility: Self.build).isEmpty)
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
        let rooms = RoomsModule(server: server, records: device.records, serverLog: { written.yield($0) })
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
        _ = try await host.rooms.invite(.person(PersonRef(friend)), to: room.id)
        let chat = await host.burrow.burrow.conversations.open(.pair(friend))
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.state == .open(players: 1, capacity: Self.spec.capacity) } }

        let startedAgain = RoomsModule(server: FakeRoomServer(), records: host.records, sentInvites: file)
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
        _ = try await host.rooms.invite(.person(PersonRef(friend)), to: room.id)
        #expect(FileManager.default.fileExists(atPath: file.path))
        let chat = await host.burrow.burrow.conversations.open(.pair(friend))

        await host.rooms.close(room.id)
        try await eventually { await MainActor.run { Self.invite(in: chat.messages.last)?.state == .closed } }
        try await eventually { !FileManager.default.fileExists(atPath: file.path) }
    }

    @Test func aListOfInvitationsThatCantBeReadIsKept() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sent-invites-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let damaged = Data("[{".utf8)
        try damaged.write(to: file)
        let host = await Device(Switchboard(), name: "Mira", scenario: .sample, sentInvites: file)
        let friend = try #require(await MainActor.run { host.burrow.burrow.friends.directory.friends.first?.id })
        let room = try await host.rooms.open(Self.spec, as: Self.mira)
        _ = try await host.rooms.invite(.person(PersonRef(friend)), to: room.id)
        #expect(try Data(contentsOf: file) == damaged)
        await host.rooms.close(room.id)
    }

    private static func invite(in message: Message?) -> RoomInvite? {
        guard case .app(let payload)? = message?.content else { return nil }
        return try? RoomInvite.decoded(from: payload.bytes, version: payload.version)
    }

    @Test func roomsWaitForABurrow() async {
        let device = await Device(Switchboard(), name: "Mira")
        let rooms = RoomsModule(server: FakeRoomServer(), records: device.records)
        await #expect(throws: Reason.noOnlineIdentity) { try await rooms.open(Self.spec, as: Self.mira) }
        #expect(await rooms.friendRooms().isEmpty)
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
    let settings = FakeSettings(world: FakeWorld(), person: "player", deviceClass: .iPhone)
    let records: RecordsModule
    let rooms: RoomsModule

    static let accounts = ["Mira": "00000000000000a1", "Ines": "00000000000000b2", "Kai": "00000000000000c3", "Noor": "00000000000000d4"]

    @MainActor init(_ board: Switchboard, name: String, scenario: BurrowFake.FakeScenario? = nil, sentInvites: URL? = nil, sayWait: Duration = .seconds(10), repeatWait: Duration = .seconds(2)) async {
        burrow = FakeBurrow(scenario ?? .fresh(name))
        me = PeerDevice(person: burrow.me, device: burrow.thisDevice)
        records = RecordsModule(server: server, settings: settings, accounts: { [weak board] _, person in board?.accounts.withLock { $0[person.rawValue] } })
        rooms = RoomsModule(server: server, records: records, sentInvites: sentInvites, sayWait: sayWait, repeatWait: repeatWait)
        board.accounts.withLock { $0[me.person.description] = Self.accounts[name] }
        await settings.register(GameRecordSettings.definitions, from: "scores", for: nil)
        try! await burrow.burrow.data.register(DataKinds.all)
        await records.connect(burrow.burrow.data, directory: burrow.burrow.friends.directory, as: me.person)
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

    func becomePlayable() { log.append(.playable(Date())) }
    func events() -> AsyncStream<EngineEvent> { log.stream() }
    func overlayRequests() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    func lan() async -> (any LANPort)? { port }
    func send(_ command: EngineCommand) async throws(Reason) {}
    func checkSharing() async throws(Reason) {}
    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {}
    func liveSettings() async -> Set<SettingID> { [] }
    func modsNotStarted() async -> [WorkshopEntryID] { [] }

    func valueSearch() async -> (any ValueSearch)? { nil }

    func end() {
        log.append(.ended(.exited, Date()))
        log.finish()
    }
}
