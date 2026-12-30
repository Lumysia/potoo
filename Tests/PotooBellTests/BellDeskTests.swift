import BurrowCore
import BurrowFake
import Foundation
import PotooBell
import PotooInterface
import PotooTestSupport
import Testing

@MainActor
struct BellDeskTests {
    private let fake = FakeBurrow()
    private let place = BellPlace(pocket: BellPocket(folder: FileManager.default.temporaryDirectory.appending(path: "bell-\(UUID().uuidString)")), secrets: MemoryBellSecrets())
    private let player: PlayerID = "player-1"
    private var friend: Person { fake.burrow.friends.directory.friends[0] }

    private func start(_ until: Date) -> MessageContent {
        MessageContent.app(AppPayload(kind: CallStart.kind, version: CallStart.version, bytes: Data([0x1b]) + withUnsafeBytes(of: UInt64(until.timeIntervalSince1970 * 1000).bigEndian) { Data($0) }))
    }

    private func keep(off: Set<NoticeKind> = [], isMuted: Bool = false, groups: [PocketPage.Group] = [], open: PlayerID = "player-1", takesCalls: Bool = false) async throws {
        try place.pocket.open(open)
        try place.pocket.keep(PocketPage(player: player, name: "Mia", friends: [PocketPage.Contact(id: friend.id, name: "Wren", isMuted: isMuted)], groups: groups, off: off, takesCalls: takesCalls))
        try place.secrets.keep(try await fake.burrow.network.bellReader(), of: player)
        try place.pocket.settle(unread: 2)
    }

    private func bell(_ content: MessageContent, in scope: Scope? = nil) throws -> Data {
        try #require(fake.bell(for: fake.receive(content, from: friend.id, in: scope)))
    }

    private func note(_ bell: Data) -> BellNote? {
        if case .note(let note) = BellDesk(place).open(bell) { note } else { nil }
    }

    @Test func aBellShowsItsMessageOnceAndCountsIt() async throws {
        try await keep()
        let first = try bell(.text("Ready?")), second = try bell(.text("Starting"))
        let note = try #require(self.note(first))
        #expect(note.sender.name == "Wren" && note.gist == .text("Ready?") && note.kind == .message)
        #expect(note.badge == 3 && !note.isQuiet)
        #expect(self.note(second)?.badge == 4)
        let again = try #require(self.note(first))
        #expect(again.isRepeat && again.badge == nil)
        try place.pocket.settle(unread: 1)
        #expect(self.note(try bell(.text("Now")))?.badge == 2)
    }

    @Test func whatTheAppShowedFirstIsARepeat() async throws {
        try await keep()
        let message = fake.receive(.text("Ready?"), from: friend.id)
        #expect(place.pocket.claim(message.id, for: player))
        #expect(!place.pocket.claim(message.id, for: player))
        #expect(place.pocket.claim(message.id, for: "player-2"))
        #expect(note(try #require(fake.bell(for: message)))?.isRepeat == true)
    }

    @Test func mutedFriendsAndKindsSwitchedOffAreQuiet() async throws {
        try await keep(isMuted: true)
        #expect(note(try bell(.text("Psst")))?.isQuiet == true)
        try await keep(off: [.message])
        #expect(note(try bell(.text("Psst")))?.isQuiet == true)
        try await keep(off: [.invitation])
        #expect(note(try bell(.text("Psst")))?.isQuiet == false)
    }

    @Test func aMessageClaimingAGroupItsSenderIsNotInIsNotShown() async throws {
        let id = try #require(fake.burrow.friends.directory.myGroups.first).id
        let group = { (members: Set<PersonID>) in PocketPage.Group(id: id, name: "Finals", isMuted: false, members: members) }
        try await keep(groups: [group([])])
        #expect(BellDesk(place).open(try bell(.text("Hi"), in: .group(id))) == .unknown)
        try await keep(isMuted: true, groups: [group([friend.id])])
        let shown = try #require(self.note(try bell(.text("Hi"), in: .group(id))))
        #expect(shown.group?.name == "Finals" && !shown.isQuiet && shown.link == Scope.group(id).link)
    }

    @Test func aCallRingsOnceForItsConversationWhileItIsFresh() async throws {
        try await keep(takesCalls: true)
        let first = try #require(note(try bell(start(.now + 60))))
        #expect(first.kind == .call && first.badge == nil && !first.tellsNothing && first.thread == Scope.pair(friend.id).callThread)
        #expect(first.call?.name == "Wren" && first.call?.link == Scope.pair(friend.id).link && first.call?.player == player)
        let second = try #require(note(try bell(start(.now + 60))))
        #expect(second.call == nil && second.isQuiet && second.tellsNothing)
        let id = try #require(first.call).id
        place.pocket.stopRing(id, in: .pair(friend.id), for: player)
        #expect(note(try bell(start(.now + 55)))?.call == nil, "a bell of the call that was dealt with")
        let late = try #require(note(try bell(start(.now - 1))))
        #expect(late.call == nil && late.gist == .call && late.isMissedCall && !late.isQuiet && !late.tellsNothing)

        let call = try #require(first.call)
        #expect(try SystemCall(payload: call.payload()).id == call.id)
        try await keep()
        let voiceless = try #require(note(try bell(start(.now + 60))))
        #expect(voiceless.call == nil && voiceless.isQuiet && voiceless.tellsNothing)
    }

    @Test func aCallCountsOnlyWhenANotificationTellsOfIt() async throws {
        try await keep(takesCalls: true)
        let call = try #require(note(try bell(start(.now + 60))))
        #expect(note(try bell(.text("Ready?")))?.badge == 3, "the system rang for the call, so nothing is unread")
        let refused = BellDesk(place).refused(call)
        #expect(refused.badge == 4 && refused.call != nil)
        #expect(place.pocket.ring(in: .pair(friend.id), for: player, until: .now + 60).isNotice)
    }

    @Test func aPushOfACallThatComesTwiceIsNoMissedCall() async throws {
        try await keep(takesCalls: true)
        let bell = try bell(start(.now + 60))
        #expect(note(bell)?.call != nil)
        guard case .note(let again) = BellDesk(place).open(bell, now: .now + 90) else { throw CancellationError() }
        #expect(again.isRepeat && again.tellsNothing && again.badge == nil)
    }

    @Test func aCallNeverRingsForLongerThanAMinute() async throws {
        try await keep(takesCalls: true)
        let call = try #require(note(try bell(start(.now + 3600)))?.call)
        #expect(call.until < .now + 61)
    }

    @Test func aBellForAPlayerWhoIsNotOpenTellsOnlyWhoseItIs() async throws {
        try await keep(open: "player-2")
        #expect(BellDesk(place).open(try bell(.text("Secret"))) == .other(player: "Mia", badge: 3))
        _ = BellDesk(place).open(try bell(start(.now + 60)))
        #expect(place.pocket.ring(in: .pair(friend.id), for: player, until: .now + 60).isFirst)
        place.forget(player)
        #expect(BellDesk(place).open(try bell(.text("Secret"))) == .unknown)
    }

    @Test func whoeverHearsOfACallFirstNamesItForAll() async throws {
        let (pocket, scope) = (place.pocket, Scope.pair(friend.id))
        let ends = Date.now + 60
        let tasks = (0..<16).map { _ in Task.detached { pocket.ring(in: scope, for: "player-1", until: ends) } }
        var claims: [RingClaim] = []
        for task in tasks { claims.append(await task.value) }
        #expect(claims.filter(\.isFirst).count == 1 && Set(claims.map(\.id)).count == 1)
    }

    @Test func aForgottenPlayersPicturesGoUnlessAnotherPlayerUsesThem() throws {
        for (player, pictures) in [(player, ["own", "shared"]), ("player-2", ["shared"])] {
            let friends = pictures.map { PocketPage.Contact(id: friend.id, name: "Wren", picture: $0) }
            try place.pocket.keep(PocketPage(player: player, name: "Mia", friends: friends, groups: [], off: []))
        }
        for name in ["own", "shared"] { try place.pocket.keep(picture: Data([1]), as: name) }
        place.pocket.forget(player)
        #expect(!place.pocket.hasPicture("own") && place.pocket.hasPicture("shared"))
    }

    @Test func aBellPlayedBackLaterIsQuietEvenAfterItsClaimIsGone() async throws {
        try await keep()
        let bell = try bell(.text("Ready?"))
        guard case .note(let inTime) = BellDesk(place).open(bell, now: Date().addingTimeInterval(47 * 3600)) else { throw CancellationError() }
        #expect(!inTime.isQuiet && inTime.badge == 3)
        place.pocket.dropOldClaims(now: Date().addingTimeInterval(41 * 24 * 3600))
        guard case .note(let late) = BellDesk(place).open(bell, now: Date().addingTimeInterval(41 * 24 * 3600)) else { throw CancellationError() }
        #expect(!late.isRepeat && late.isQuiet && late.badge == nil)
    }

    @Test func aBellNoKeyHereOpensSaysNothing() async throws {
        try await keep()
        let stranger = FakeBurrow()
        _ = try await stranger.burrow.network.bellReader()
        let foreign = try #require(stranger.bell(for: stranger.receive(.text("Hi"), from: stranger.burrow.friends.directory.friends[0].id)))
        for bell in [foreign, Data(), Data(repeating: 7, count: 2880)] { #expect(BellDesk(place).open(bell) == .unknown) }
    }

    @Test func onlyOldClaimsAndUnusedPicturesGo() async throws {
        try await keep()
        let message = fake.receive(.text("Ready?"), from: friend.id).id
        #expect(place.pocket.claim(message, for: player))
        place.pocket.dropOldClaims()
        #expect(!place.pocket.claim(message, for: player))
        place.pocket.dropOldClaims(now: Date().addingTimeInterval(41 * 24 * 3600))
        #expect(place.pocket.claim(message, for: player))

        try place.pocket.keep(picture: Data([1]), as: "cat-blue.jpg")
        try place.pocket.keep(picture: Data([2]), as: "old.jpg")
        try place.pocket.keep(PocketPage(player: player, name: "Mia", friends: [PocketPage.Contact(id: friend.id, name: "Wren", picture: "cat-blue.jpg")], groups: []))
        #expect(place.pocket.picture("cat-blue.jpg") == Data([1]) && !place.pocket.hasPicture("old.jpg"))
    }
}
