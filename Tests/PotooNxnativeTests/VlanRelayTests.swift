import Foundation
import NxnativeVlanEngine
import PotooInterface
import PotooLoopback
import Testing
@testable import PotooKeeping
@testable import PotooNxnative
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@Suite struct VlanRelayTests {
    static let me = LANAddress(10, 13, 0, 2)
    static let other = LANAddress(10, 13, 0, 3)
    static let plan = LANPlan(address: me, prefixLength: 16, server: LANAddress(10, 13, 255, 252), natCheck: [LANAddress(10, 13, 255, 253), LANAddress(10, 13, 255, 254)])

    @Test func theEnginesOwnHookTalksToTheRelayBothWays() async throws {
        let relay = try VlanRelay.start(Self.plan)
        defer { relay.stop() }
        setenv("DM_VLAN_IP", "\(Self.me)/16", 1)
        setenv("DM_VLAN_RELAY", "127.0.0.1:\(relay.port)", 1)
        setenv("DM_VLAN_PORTS", "1", 1)
        #expect(dm_vlan_config(nil, nil) == 0)

        let udp = Game.open(Loopback.datagram)
        defer { _ = close(udp) }
        var sent = relay.datagrams().makeAsyncIterator()
        #expect(dm_vlan_sendto(udp, "hello", 5, 0, Self.other.value.bigEndian, UInt16(9100).bigEndian) == 5)
        let out = try #require(await sent.next())
        #expect(out.to == LANEndpoint(Self.other, 9100))
        #expect(out.from == LANEndpoint(Self.me, Loopback.localPort(of: udp)))
        #expect(out.payload == Data("hello".utf8))

        await relay.deliver(LANDatagram(from: LANEndpoint(Self.other, 9100), to: out.from, payload: Data("hi".utf8)))
        let reply = try #require(Game.receive(udp))
        #expect(reply.bytes == Data("hi".utf8))
        #expect(reply.from == LANEndpoint(Self.other, 9100))

        var opened = relay.connections().makeAsyncIterator()
        let outbound = Game.open(Loopback.stream)
        defer { _ = close(outbound) }
        #expect(dm_vlan_connect(outbound, LANAddress(10, 13, 255, 252).value.bigEndian, UInt16(443).bigEndian) == 0)
        let connection = try #require(await opened.next())
        #expect(connection.to == LANEndpoint(LANAddress(10, 13, 255, 252), 443))
        #expect(connection.from.address == Self.me)
        #expect(Game.write(outbound, "ping"))
        #expect(await connection.stream.receive() == Data("ping".utf8))
        try await connection.stream.send(Data("pong".utf8))
        #expect(Game.read(outbound) == Data("pong".utf8))
        await connection.stream.finish()
        #expect(Game.read(outbound) == Data())

        let listener = Game.open(Loopback.stream)
        defer { _ = close(listener) }
        #expect(dm_vlan_bind(listener, 0) == 0)
        #expect(listen(listener, 4) == 0)
        dm_vlan_open(listener)
        // macOS delivers on the loopback after the send returned, in order: a peer hears from the game after the relay does.
        #expect(dm_vlan_sendto(udp, "join", 4, 0, Self.other.value.bigEndian, UInt16(9100).bigEndian) == 4)
        #expect(await sent.next()?.payload == Data("join".utf8))
        let port = Loopback.localPort(of: listener)
        let arrival = Task.detached { Game.take(listener) }
        let inbound = try await relay.connect(from: LANEndpoint(Self.other, 5555), to: LANEndpoint(Self.me, port))
        let accepted = try #require(await arrival.value)
        defer { _ = close(accepted.fd) }
        #expect(accepted.from == LANEndpoint(Self.other, 5555))
        try await inbound.send(Data("knock".utf8))
        #expect(Game.read(accepted.fd) == Data("knock".utf8))
        #expect(Game.write(accepted.fd, "come in"))
        #expect(await inbound.receive() == Data("come in".utf8))
        await inbound.close()

        let service = try #require(Loopback.bound(Loopback.stream, port: 0))
        defer { _ = close(service) }
        #expect(listen(service, 4) == 0)
        await #expect(throws: Reason.notFound) { try await relay.connect(from: LANEndpoint(Self.other, 5555), to: LANEndpoint(Self.me, Loopback.localPort(of: service))) }
        let socket = try #require(Loopback.bound(Loopback.datagram, port: 0))
        defer { _ = close(socket) }
        await relay.deliver(LANDatagram(from: LANEndpoint(Self.other, 9100), to: LANEndpoint(Self.me, Loopback.localPort(of: socket)), payload: Data("spam".utf8)))
        await relay.deliver(LANDatagram(from: LANEndpoint(Self.other, 9100), to: out.from, payload: Data("last".utf8)))
        #expect(Game.receive(udp)?.bytes == Data("last".utf8))
        var one: UInt8 = 0
        #expect(recv(socket, &one, 1, Int32(MSG_DONTWAIT)) < 0, "only the game's own ports hear the room")

        dm_vlan_close(listener)
        #expect(dm_vlan_sendto(udp, "over", 4, 0, Self.other.value.bigEndian, UInt16(9100).bigEndian) == 4)
        #expect(await sent.next()?.payload == Data("over".utf8))
        await #expect(throws: Reason.notFound, "nor one the game has closed") { try await relay.connect(from: LANEndpoint(Self.other, 5555), to: LANEndpoint(Self.me, port)) }
    }

    @Test func theFriendListIsEveryOtherSeatThenTheFriendsNotSeated() {
        let guest = LaunchEnvironment.networkAccount(of: "guest")
        let seats = SeatTable(room: "room", version: 2, seats: [
            Seat(number: 1, person: "host", device: "d1", userSlot: .primary, account: "00000000000000a1", name: "Host"),
            Seat(number: 2, person: "guest", device: "d2", userSlot: .primary, account: guest, name: "Tab\tand a very long name that goes past thirty-two bytes"),
        ])
        let friends = [
            SessionFriend(person: "guest", name: "Guest", online: true),
            SessionFriend(person: "away", name: "Away", online: false),
            SessionFriend(person: "about", name: "About", online: true),
        ]
        let text = FriendList.text(friends: friends, online: OnlineParameters(seat: 1, seats: seats, lan: Self.plan))
        #expect(text == [
            "\(guest)\t2\t0\tTaband a very long name that goe\n",
            "\(LaunchEnvironment.networkAccount(of: "away"))\t0\t0\tAway\n",
            "\(LaunchEnvironment.networkAccount(of: "about"))\t1\t0\tAbout\n",
        ].joined())
        #expect(FriendList.text(friends: friends, online: nil).components(separatedBy: "\n").count == 4)
        #expect(FriendList.nickname("ゆうき😀ゆうき😀ゆうき😀ゆうき😀").utf8.count <= FriendList.nicknameBytes)
    }
}

private enum Game {
    static func open(_ type: Int32) -> Int32 {
        let fd = socket(AF_INET, type, 0)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    static func receive(_ fd: Int32) -> (bytes: Data, from: LANEndpoint)? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        var address: UInt32 = 0
        var port: UInt16 = 0
        let size = dm_vlan_recvfrom(fd, &buffer, buffer.count, 0, &address, &port)
        guard size >= 0 else { return nil }
        return (Data(buffer[0..<size]), LANEndpoint(LANAddress(UInt32(bigEndian: address)), UInt16(bigEndian: port)))
    }

    static func write(_ fd: Int32, _ text: String) -> Bool {
        Array(text.utf8).withUnsafeBytes { Loopback.write(fd, $0.baseAddress!, $0.count) == $0.count }
    }

    static func read(_ fd: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        let size = recv(fd, &buffer, buffer.count, 0)
        return size < 0 ? nil : Data(buffer[0..<size])
    }

    static func take(_ listener: Int32) -> (fd: Int32, from: LANEndpoint)? {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { return nil }
        var address: UInt32 = 0
        var port: UInt16 = 0
        guard dm_vlan_accepted(fd, &address, &port) == 0 else { return nil }
        return (fd, LANEndpoint(LANAddress(UInt32(bigEndian: address)), UInt16(bigEndian: port)))
    }
}
