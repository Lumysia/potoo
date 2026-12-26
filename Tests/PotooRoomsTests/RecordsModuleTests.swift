import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooRooms

@Suite(.timeLimit(.minutes(1)))
struct RecordsModuleTests {
    private let title = RoomsModuleTests.spec.title
    private let mira = "00000000000000a1", ines = "00000000000000b2"

    private func seat(_ account: String, _ name: String) -> SeatRequest {
        SeatRequest(title: "0100000000010000", userSlot: .primary, account: account, name: name, compatibility: RoomsModuleTests.build)
    }

    private func room() async throws -> (host: Device, guest: Device, id: RoomRef, pass: RoomPass) {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(RoomsModuleTests.spec, as: seat(mira, "Mira"))
        let pass = try #require(room.hosting?.pass)
        _ = try await guest.rooms.enter(.pass(pass), as: seat(ines, "Ines"))
        return (host, guest, room.id, pass)
    }

    private func befriend(_ name: String, account: String, on device: Device, board: Switchboard, sharing records: [KeptRecord]) async throws -> PersonID {
        let friend = await device.burrow.requestFriendship(from: Profile(name: name))
        try await device.burrow.burrow.friends.accept(friend)
        board.accounts.withLock { $0[friend.description] = account }
        let shared = records.map { GameRecord(title: title, account: $0.account, key: $0.key, value: $0.value!) }
        try await device.burrow.share(Dictionary(uniqueKeysWithValues: shared.map { ($0.recordKey, $0) }), in: RecordsModule.shared, from: friend)
        return friend
    }

    private func shared(_ device: Device) async -> [GameRecord] {
        Array(((try? await device.burrow.burrow.data.values(in: RecordsModule.shared)) ?? [:]).values)
    }

    private func unshared(_ device: Device) async -> [GameRecord] {
        ((try? await device.burrow.burrow.data.values(in: RecordsModule.unshared)) ?? [:]).values.map(\.record)
    }

    @Test func eachPlayersDeviceStoresItsOwnRecordAndNobodyElses() async throws {
        let (host, guest, _, _) = try await room()
        await host.server.change(KeptRecord(account: mira, key: "rank", value: Data([15])))
        await host.server.change(KeptRecord(account: ines, key: "rank", value: Data([17])))
        await host.server.change(KeptRecord(account: "00000000000000c3", key: "rank", value: Data([9])))
        try await eventually { await shared(guest).map(\.value) == [Data([17])] }
        let hosts = await shared(host)
        #expect(hosts.map(\.account) == [mira] && hosts.first?.title == title)
        #expect(hosts.first?.made != nil)

        await host.server.change(KeptRecord(account: ines, key: "rank", value: nil))
        try await eventually { await shared(guest).isEmpty }
    }

    @Test func aHostsServerGetsAFriendsRecordsOnlyUnderThatFriendsAccount() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Ines")
        let real = KeptRecord(account: mira, key: "rank", value: Data([15]))
        _ = try await befriend("Mira", account: mira, on: host, board: board, sharing: [
            real,
            KeptRecord(account: ines, key: "rank", value: Data([99])),
            KeptRecord(account: "00000000000000c3", key: "rank", value: Data([98])),
        ])
        await host.records.store(KeptRecord(account: ines, key: "rank", value: Data([17])), of: title, session: nil)
        await host.records.store(KeptRecord(account: ines, key: "rank", value: Data([1])), of: "0100000000020000", session: nil)
        _ = try await host.rooms.open(RoomsModuleTests.spec, as: seat(ines, "Ines"))
        #expect(Set(await host.server.held) == [real, KeptRecord(account: ines, key: "rank", value: Data([17]))])
    }

    @Test func aGuestUnderSomebodyElsesAccountGetsNoSeat() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        let room = try await host.rooms.open(RoomsModuleTests.spec, as: seat(mira, "Mira"))
        let pass = try #require(room.hosting?.pass)
        await #expect(throws: Reason.roomNotAllowed) { try await guest.rooms.enter(.pass(pass), as: seat("00000000000000c3", "Ines")) }
        #expect(await host.rooms.state(of: room.id)?.seats.seats.map(\.account) == [mira])
        #expect(try await guest.rooms.enter(.pass(pass), as: seat(ines, "Ines")).seat == 2)
    }

    @Test func aGuestBringsItsOwnRecordsToAHostSharedOrNot() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        try await guest.settings.set(GameRecordSettings.shareScores, to: .bool(false), layer: .person, for: title)
        await guest.records.store(KeptRecord(account: ines, key: "rank", value: Data([17])), of: title, session: nil)
        await guest.records.store(KeptRecord(account: mira, key: "rank", value: Data([99])), of: title, session: nil)
        #expect(await shared(guest).isEmpty)
        let room = try await host.rooms.open(RoomsModuleTests.spec, as: seat(mira, "Mira"))
        _ = try await guest.rooms.enter(.pass(try #require(room.hosting?.pass)), as: seat(ines, "Ines"))
        try await eventually { await host.server.held == [KeptRecord(account: ines, key: "rank", value: Data([17]))] }
    }

    @Test func aRecordThatChangesAfterItsPlayerLeftReachesThemWhenTheyComeBack() async throws {
        let (host, guest, id, pass) = try await room()
        await guest.rooms.leave(id)
        try await eventually { await host.rooms.state(of: id)?.seats.seats.count == 1 }
        await host.server.change(KeptRecord(account: ines, key: "rank", value: Data([17])))
        await host.server.change(KeptRecord(account: ines, key: "rank", value: Data([18])))
        try await eventually { await host.rooms.rooms[id]?.host?.undelivered[ines]?.count == 1 }
        #expect(await shared(guest).isEmpty)

        _ = try await guest.rooms.enter(.pass(pass), as: seat(ines, "Ines"))
        try await eventually { await shared(guest).map(\.value) == [Data([18])] }
        #expect(await host.rooms.rooms[id]?.host?.undelivered.isEmpty == true)
    }

    @Test func turningSharingOffMovesAGamesRecordsOutOfFriendsReachAndBack() async throws {
        let device = await Device(Switchboard(), name: "Mira")
        let score = FakeRoomServer.score(120, on: "1", account: mira)
        await device.records.store(score, of: title, session: nil)
        await device.records.store(score, of: "0100000000020000", session: nil)
        #expect(await shared(device).count == 2)

        try await device.settings.set(GameRecordSettings.shareScores, to: .bool(false), layer: .person, for: title)
        try await eventually { await unshared(device).map(\.title) == [title] }
        try await eventually { await shared(device).map(\.title) == ["0100000000020000"] }
        #expect(await device.records.stored(of: title)?.count == 1)

        try await device.settings.set(GameRecordSettings.shareScores, to: .bool(true), layer: .person, for: title)
        try await eventually { await unshared(device).isEmpty }
        #expect(await shared(device).count == 2)
    }

    @Test func ofARecordInBothKindsTheNewerIsKept() async throws {
        let device = await Device(Switchboard(), name: "Mira")
        let data = await device.burrow.burrow.data
        let old = GameRecord(title: title, account: mira, key: "rank", value: Data([1]), made: Date(timeIntervalSince1970: 1))
        let new = GameRecord(title: title, account: mira, key: "rank", value: Data([2]), made: Date(timeIntervalSince1970: 2))
        try await data.set(old, for: old.recordKey, in: RecordsModule.shared)
        try await data.set(Unshared(new), for: new.recordKey, in: RecordsModule.unshared)
        #expect(await device.records.known(of: title).map(\.value) == [Data([2])])
        try await device.settings.set(GameRecordSettings.shareScores, to: .bool(true), layer: .person, for: title)
        try await eventually { await unshared(device).isEmpty }
        #expect(await shared(device) == [new])
    }

    @Test func boardsMergeThePersonAndTheirFriendsBestFirst() async throws {
        let board = Switchboard()
        let device = await Device(board, name: "Ines")
        let friend = try await befriend("Mira", account: mira, on: device, board: board, sharing: [
            FakeRoomServer.score(300, on: "2", account: mira),
            FakeRoomServer.score(41, on: "10", account: mira, order: .lowestFirst),
            FakeRoomServer.score(999, on: "2", account: ines),
            KeptRecord(account: mira, key: "document", value: Data([1])),
        ])
        await device.records.store(FakeRoomServer.score(500, on: "2", account: ines), of: title, session: nil)
        await device.records.store(FakeRoomServer.score(52, on: "10", account: ines, order: .lowestFirst), of: title, session: nil)
        let me = PersonRef(device.me.person), her = PersonRef(friend)

        let boards = await device.records.boards(of: title)
        #expect(boards.map(\.id) == ["2", "10"])
        #expect(boards[0].scores.map(\.person) == [me, her] && boards[0].scores.map(\.value) == [500, 300])
        #expect(boards[1].scores.map(\.person) == [her, me] && boards[1].gameOrder == .lowestFirst)

        try await device.records.label("2", of: title, name: "Sprint", order: .lowestFirst, unit: .hundredths)
        let labelled = try #require(await device.records.boards(of: title).first { $0.id == "2" })
        #expect(labelled.label?.name == "Sprint" && labelled.unit == .hundredths)
        #expect(labelled.scores.map(\.person) == [her, me])
    }

    @Test func whatAPersonCallsABoardIsReadByTheirOwnDevicesOnly() async throws {
        #expect(BoardLabel.descriptor.category == .record(.latestPerKey, .own))
        let device = await Device(Switchboard(), name: "Ines")
        await device.records.store(FakeRoomServer.score(5, on: "1", account: ines), of: title, session: nil)
        try await device.records.label("1", of: title, name: "Mine", order: nil, unit: nil)
        #expect(await device.records.boards(of: title).first?.label?.name == "Mine")
        try await device.records.label("1", of: title, name: nil, order: nil, unit: nil)
        #expect(await device.records.boards(of: title).first?.label == nil)
    }

    @Test func scoresThatCameTogetherAreFromTheSaveUntilOneChanges() async throws {
        let device = await Device(Switchboard(), name: "Ines")
        for board in ["1", "2", "3"] {
            await device.records.store(FakeRoomServer.score(30, on: board, account: ines), of: title, session: nil)
        }
        #expect(await device.records.boards(of: title).map(\.isPlayed) == [false, false, false])
        await device.records.store(FakeRoomServer.score(45, on: "2", account: ines), of: title, session: nil)
        #expect(await device.records.boards(of: title).map(\.isPlayed) == [false, true, false])
        await device.records.store(FakeRoomServer.score(50, on: "2", account: ines), of: title, session: nil)
        #expect(await device.records.boards(of: title).map(\.isPlayed) == [false, true, false])
    }

    @Test func aScoreThatCameAloneWasPlayed() async throws {
        let device = await Device(Switchboard(), name: "Ines")
        await device.records.store(FakeRoomServer.score(30, on: "1", account: ines), of: title, session: nil)
        #expect(await device.records.boards(of: title).map(\.isPlayed) == [true])
    }

    @Test func aBoardWhereSavesDisagreeIsPlayed() {
        let scores = [30, 30].map { BoardScore(person: PersonRef("\(UUID())"), value: $0, isFromSave: true) }
        #expect(!ScoreBoard(id: "1", gameName: "1", scores: scores).isPlayed)
        #expect(ScoreBoard(id: "1", gameName: "1", scores: scores + [BoardScore(person: "c", value: 41, isFromSave: true)]).isPlayed)
    }

    @Test func deletingAGamesRecordsLeavesOtherGamesAndFriends() async throws {
        let board = Switchboard()
        let device = await Device(board, name: "Ines")
        _ = try await befriend("Mira", account: mira, on: device, board: board, sharing: [FakeRoomServer.score(1, on: "1", account: mira)])
        for game in [title, "0100000000020000"] { await device.records.store(FakeRoomServer.score(2, on: "1", account: ines), of: game, session: nil) }
        #expect(await device.records.stored(of: title)?.count == 1)
        try await device.records.delete(of: title)
        #expect(await device.records.stored(of: title) == nil)
        #expect(await device.records.stored(of: "0100000000020000")?.count == 1)
        #expect(await device.records.boards(of: title).first?.scores.map(\.value) == [1])
    }

    @Test func hidingScoresKeepsOnlyThatPlayersBoardsToTheirOwn() async throws {
        let (host, guest, _, _) = try await room()
        #expect(await host.server.seeingOwnOnly.isEmpty)
        try await guest.settings.set(GameRecordSettings.showScores, to: .bool(false), layer: .person, for: title)
        try await eventually { await host.server.seeingOwnOnly == [ines] }
        try await host.settings.set(GameRecordSettings.showScores, to: .bool(false), layer: .person, for: nil)
        try await eventually { await host.server.seeingOwnOnly == [ines, mira] }
        try await guest.settings.set(GameRecordSettings.showScores, to: .bool(true), layer: .person, for: title)
        try await eventually { await host.server.seeingOwnOnly == [mira] }
    }

    @Test func eachPlayersFriendsReachTheHostsServerAndFollowTheirList() async throws {
        let board = Switchboard()
        let host = await Device(board, name: "Mira"), guest = await Device(board, name: "Ines")
        let kai = "00000000000000c3", noor = "00000000000000d4"
        _ = try await befriend("Kai", account: kai, on: host, board: board, sharing: [])
        let friend = try await befriend("Noor", account: noor, on: guest, board: board, sharing: [])
        let room = try await host.rooms.open(RoomsModuleTests.spec, as: seat(mira, "Mira"))
        _ = try await guest.rooms.enter(.pass(try #require(room.hosting?.pass)), as: seat(ines, "Ines"))
        try await eventually { await host.server.friends == [mira: [kai], ines: [noor]] }

        try await guest.burrow.burrow.friends.remove(friend)
        try await eventually { await host.server.friends == [mira: [kai], ines: []] }
    }
}
