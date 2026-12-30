@testable import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite(.serialized, .timeLimit(.minutes(1))) struct RoomSessionTests {
    @Test func aRoomSessionPlaysOnTheRelayWithItsSeatsAccountAndFriends() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let host = Seat(number: 1, person: "host", device: "d1", userSlot: .primary, account: "00000000000000a1", name: "Host")
        let mine = Seat(number: 2, person: "me", device: "d2", userSlot: .primary, account: "00000000000000b2", name: "Wren")
        let online = OnlineParameters(seat: 2, seats: SeatTable(room: "room", version: 2, seats: [host, mine]), services: [.nex], lan: VlanRelayTests.plan)
        var plan = try game.plan("frame go:next exit:0")
        plan.online = online
        plan.offline = false
        await #expect(throws: Reason.engineTooOldForRooms, "an engine that doesn't name its ports would open the whole device to the room") { try await game.runtime.start(plan) }
        try game.engine(names: .vlanPorts)
        let session = try await game.runtime.start(plan)
        let lan = try #require(await session.lan())
        let friends = game.root.appendingPathComponent("engine/sessions/\(plan.id.rawValue)/friends.tsv")
        #expect(try String(contentsOf: friends, encoding: .utf8) == "00000000000000a1\t2\t0\tHost\n")

        let joined = Seat(number: 3, person: "third", device: "d3", userSlot: .primary, account: "00000000000000c3", name: "Ash")
        try await session.send(.seats(SeatTable(room: "room", version: 3, seats: [host, mine, joined])))
        #expect(try String(contentsOf: friends, encoding: .utf8) == "00000000000000a1\t2\t0\tHost\n00000000000000c3\t2\t0\tAsh\n")

        let stream = session.events()
        game.go()
        for await _ in stream {}
        let environment = try game.launchEnvironment(plan.id)
        let relay = try #require((lan as? VlanRelay)?.port)
        for line in ["DM_NETWORK=vlan", "DM_VLAN_IP=10.13.0.2/16", "DM_VLAN_RELAY=127.0.0.1:\(relay)", "DM_VLAN_PORTS=1", "DM_ROOM_SERVER=10.13.255.252",
                     "DM_ROOM_NAT=10.13.255.253", "DM_ROOM_NAT_ALT=10.13.255.254", "DM_NSA_ID=00000000000000b2", "DM_ROOM_NICK=Wren", "DM_ONLINE_FRIENDS=\(friends.path)"] {
            #expect(environment.contains(line + "\n"), "\(line)")
        }
        var datagrams = lan.datagrams().makeAsyncIterator()
        #expect(await datagrams.next() == nil, "the relay stops with the session")
    }

    @Test func anOnlinePlayerOutsideARoomHasTheirPictureAndFriendsWhichFollowChanges() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        var plan = try game.plan("frame go:next exit:0")
        plan.onlineIdentity = "me"
        plan.users = [.primary: SessionUser(name: "Wren", picture: Data("jpeg bytes".utf8))]
        plan.friends = [SessionFriend(person: "ash", name: "Ash", online: false)]
        let collection = game.root.appendingPathComponent("Amiibo", isDirectory: true)
        plan.overlays = [LaunchOverlay(entry: "amiibo", role: .amiibo, location: collection)]
        let session = try await game.runtime.start(plan)
        let folder = game.root.appendingPathComponent("engine/sessions/\(plan.id.rawValue)")
        let friends = folder.appendingPathComponent("friends.tsv")
        let ash = LaunchEnvironment.networkAccount(of: "ash")
        #expect(try String(contentsOf: friends, encoding: .utf8) == "\(ash)\t0\t0\tAsh\n")

        try await session.send(.friends([SessionFriend(person: "ash", name: "Ash", online: true)]))
        #expect(try String(contentsOf: friends, encoding: .utf8) == "\(ash)\t1\t0\tAsh\n")
        await #expect(throws: Reason.self) { try await session.send(.seats(SeatTable(room: "room", version: 1, seats: []))) }

        let stream = session.events()
        game.go()
        for await _ in stream {}
        let environment = try game.launchEnvironment(plan.id)
        let picture = folder.appendingPathComponent("picture.jpg")
        for line in ["DM_ONLINE_FRIENDS=\(friends.path)", "DM_ROOM_PICTURE=\(picture.path)", "DM_NSA_ID=\(LaunchEnvironment.networkAccount(of: "me"))", "DM_ALBUM_DIR=\(game.root.path)/screenshots", "DM_AMIIBO_DIR=\(collection.path)"] {
            #expect(environment.contains(line + "\n"), "\(line)")
        }
    }

    @Test func aSessionOutsideARoomHasNoLAN() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("go:next exit:0"))
        #expect(await session.lan() == nil)
        await #expect(throws: Reason.self) { try await session.send(.seats(SeatTable(room: "room", version: 1, seats: []))) }
        let stream = session.events()
        game.go()
        for await _ in stream {}
    }
}
