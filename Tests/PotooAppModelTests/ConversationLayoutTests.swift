import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ConversationLayoutTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func text(_ source: Message, from sender: PersonID? = nil, minutes: Double, _ text: String = "Hi") -> Message {
        Message(id: source.id, sender: sender ?? source.sender, sentAt: noon.addingTimeInterval(minutes * 60), content: .text(text), delivery: source.delivery, receipts: source.receipts, isRead: true)
    }

    private func bubbles(_ rows: [ConversationRow]) -> [Bubble] {
        rows.compactMap { if case .bubble(let bubble) = $0 { bubble } else { nil } }
    }

    private func fixture() async -> (me: PersonID, friend: Person, other: Person, mine: Message, theirs: Message) {
        let fake = FakeBurrow()
        let people = await fake.burrow.friends.directory.friends
        let friend = people[0], other = people[1]
        let theirs = fake.receive(.text("x"), from: friend.id)
        let mine = fake.receive(.text("y"), from: fake.me)
        return (fake.me, friend, other, mine, theirs)
    }

    @Test func aChatStartsWithATimeHeadingAndRunsOfOneSenderAreGrouped() async throws {
        let f = await fixture()
        let messages = [text(f.theirs, minutes: 0), text(f.theirs, minutes: 1), text(f.theirs, minutes: 2), text(f.mine, minutes: 3), text(f.theirs, minutes: 4)]
        let rows = ConversationLayout.rows(for: messages, me: f.me, isGroup: false, calendar: calendar)
        #expect(rows.count == 6)
        guard case .timestamp(let first) = rows[0] else { Issue.record("no heading first"); return }
        #expect(first == noon)
        #expect(bubbles(rows).map(\.position) == [.first, .middle, .last, .single, .single])
        #expect(bubbles(rows).map(\.isMine) == [false, false, false, true, false])
    }

    @Test func aLongPauseAndANewDayBothGetAHeadingAndBreakTheRun() async throws {
        let f = await fixture()
        let messages = [text(f.theirs, minutes: 0), text(f.theirs, minutes: 59), text(f.theirs, minutes: 59 + 60), text(f.theirs, minutes: 24 * 60 + 5)]
        let rows = ConversationLayout.rows(for: messages, me: f.me, isGroup: false, calendar: calendar)
        let headings = rows.compactMap { if case .timestamp(let date) = $0 { date } else { nil } }
        #expect(headings.count == 3)
        #expect(bubbles(rows).map(\.position) == [.first, .last, .single, .single])
    }

    @Test func namesAndPicturesAppearOnlyInGroupsOncePerRun() async throws {
        let f = await fixture()
        let messages = [text(f.theirs, minutes: 0), text(f.theirs, minutes: 1), text(f.mine, minutes: 2), text(f.theirs, from: f.other.id, minutes: 3)]
        let group = bubbles(ConversationLayout.rows(for: messages, me: f.me, isGroup: true, calendar: calendar))
        #expect(group.map(\.showsSender) == [true, false, false, true])
        #expect(group.map(\.showsAvatar) == [false, true, false, true])
        let pair = bubbles(ConversationLayout.rows(for: messages, me: f.me, isGroup: false, calendar: calendar))
        #expect(pair.allSatisfy { !$0.showsSender && !$0.showsAvatar })
    }

    @Test func aMemberWhoIsNotAFriendStartsTheirOwnRunRightAfterSomeoneElse() async throws {
        let f = await fixture()
        let unknown = FakeScenario.fresh("x").me
        let messages = [text(f.theirs, minutes: 0), text(f.theirs, from: unknown, minutes: 0.2), text(f.theirs, from: unknown, minutes: 0.4), text(f.theirs, minutes: 1)]
        let group = bubbles(ConversationLayout.rows(for: messages, me: f.me, isGroup: true, calendar: calendar))
        #expect(group.map(\.position) == [.single, .first, .last, .single])
        #expect(group.map(\.showsSender) == [true, true, false, true])
        #expect(group.map(\.showsAvatar) == [true, false, true, true])
    }

    @Test func anUnsentMessageLeavesTheNameAndPictureToTheMessagesAroundIt() async throws {
        let f = await fixture()
        var unsent = text(f.theirs, minutes: 1)
        unsent.content = .retracted
        let messages = [text(f.theirs, minutes: 0), unsent, text(f.theirs, minutes: 2)]
        let group = bubbles(ConversationLayout.rows(for: messages, me: f.me, isGroup: true, calendar: calendar))
        #expect(group.first?.showsSender == true && group.first?.showsAvatar == true)
        #expect(group.last?.showsSender == true && group.last?.showsAvatar == true)
    }

    @Test func deliveryStatusShowsOnlyUnderTheLatestMessageSent() async throws {
        let f = await fixture()
        let messages = [text(f.mine, minutes: 0), text(f.mine, minutes: 1), text(f.theirs, minutes: 2)]
        let rows = bubbles(ConversationLayout.rows(for: messages, me: f.me, isGroup: false, calendar: calendar))
        #expect(rows.map(\.showsStatus) == [false, true, false])
    }

    @Test func aCardIsNeverPartOfARun() async throws {
        let f = await fixture()
        var card = text(f.theirs, minutes: 1)
        card.content = .app(AppPayload(kind: "potoo.room-invite", version: 1, bytes: Data()))
        let messages = [text(f.theirs, minutes: 0), card, text(f.theirs, minutes: 2)]
        let rows = bubbles(ConversationLayout.rows(for: messages, me: f.me, isGroup: false, calendar: calendar))
        #expect(rows.map(\.position) == [.single, .single, .single])
    }

    @Test func anEmptyChatHasNoRows() async throws {
        let f = await fixture()
        #expect(ConversationLayout.rows(for: [], me: f.me, isGroup: false).isEmpty)
    }
}
