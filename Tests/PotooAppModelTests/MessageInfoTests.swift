import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct MessageInfoTests {
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func sent(in scope: (FakeBurrow, [Person]) -> Scope) async -> (fake: FakeBurrow, people: [Person], message: Message) {
        let fake = FakeBurrow()
        let people = fake.burrow.friends.directory.people.values.sorted { $0.id < $1.id }
        let message = fake.receive(.text("Hi"), from: fake.me, in: scope(fake, people))
        return (fake, people, message)
    }

    private func with(_ message: Message, _ receipts: MessageReceipts, delivery: Delivery? = nil) -> Message {
        Message(id: message.id, sender: message.sender, sentAt: message.sentAt, content: message.content, delivery: delivery ?? message.delivery, receipts: receipts, isRead: true)
    }

    private func group(_ fake: FakeBurrow) -> Scope {
        .group(fake.burrow.friends.directory.groups.keys.sorted()[0])
    }

    @Test func aGroupSaysHowManyReadUntilEveryoneHas() async throws {
        let f = await sent { fake, _ in group(fake) }
        let ana = f.people[0].id, ben = f.people[1].id
        #expect(ShownStatus(with(f.message, MessageReceipts(delivered: [ana, ben], awaited: [ana, ben]), delivery: .received), directory: f.fake.burrow.friends.directory) == .delivered)
        #expect(ShownStatus(with(f.message, MessageReceipts(read: [ana], delivered: [ana, ben], awaited: [ben])), directory: f.fake.burrow.friends.directory) == .readBy(1))
        #expect(ShownStatus(with(f.message, MessageReceipts(read: [ana, ben], delivered: [ana, ben])), directory: f.fake.burrow.friends.directory) == .readByEveryone)
        #expect(ShownStatus(with(f.message, MessageReceipts(read: [ana], delivered: [ana, ben], unshared: [ben])), directory: f.fake.burrow.friends.directory) == .readByEveryone)
    }

    @Test func aPairSaysRead() async throws {
        let f = await sent { _, people in .pair(people[0].id) }
        let ana = f.people[0].id
        #expect(ShownStatus(with(f.message, MessageReceipts(read: [ana], delivered: [ana])), directory: f.fake.burrow.friends.directory) == .read)
    }

    @Test func aWaitingMessageSaysWhatMovesItOn() async throws {
        let f = await sent { _, people in .pair(people.first { !$0.presence.isOnline }!.id) }
        guard case .pair(let person) = f.message.id.scope else { return }
        let directory = f.fake.burrow.friends.directory
        func status(_ delivery: Delivery, after wait: TimeInterval, isOffline: Bool = false) -> ShownStatus? {
            ShownStatus(with(f.message, MessageReceipts(awaited: [person]), delivery: delivery), directory: directory, isOffline: isOffline, now: f.message.sentAt.addingTimeInterval(wait))
        }
        let name = directory.name(of: person)
        #expect(status(.local, after: 1) == .sending)
        #expect(status(.local, after: 1, isOffline: true) == .unsent(.internet))
        #expect(status(.local, after: 60) == .unsent(.person(name)))
        #expect(status(.held(.ownDevice), after: 60) == .unsent(.person(name)))
        #expect(status(.held(.mail), after: 1) == .held(.person(name)))
        let online = try #require(directory.friends.first { $0.presence.isOnline }).id
        let other = f.fake.receive(.text("Hi"), from: f.fake.me, in: .pair(online))
        #expect(ShownStatus(with(other, MessageReceipts(), delivery: .local), directory: directory, now: other.sentAt.addingTimeInterval(60)) == .unsent(.nextTry))
    }

    @Test func theNetworkIsCheckedOnlyWhileAMessageWaitsOnAnOnlineDevice() async throws {
        let f = await sent { _, people in .pair(people[0].id) }
        let directory = f.fake.burrow.friends.directory
        let waiting = with(f.message, MessageReceipts(), delivery: .local)
        #expect(ShownStatus.isWorthChecking(waiting, directory: directory, isOffline: false))
        #expect(!ShownStatus.isWorthChecking(waiting, directory: directory, isOffline: true))
        #expect(!ShownStatus.isWorthChecking(with(f.message, MessageReceipts(delivered: [f.people[0].id]), delivery: .received), directory: directory, isOffline: false))
        #expect(!ShownStatus.isWorthChecking(nil, directory: directory, isOffline: false))
    }

    @Test func theInfoListsWhoReadInOrderThenWhoHasItThenWhoItWaitsFor() async throws {
        let f = await sent { fake, _ in group(fake) }
        let directory = f.fake.burrow.friends.directory
        let people = f.people.map(\.id)
        let early = people[0], late = people[1], holding = people[2], silent = people[3], away = people[4]
        let receipts = MessageReceipts(
            read: [early, late],
            readAt: [early: noon, late: noon.addingTimeInterval(60)],
            delivered: [early, late, holding, silent],
            awaited: [holding, away],
            unshared: [silent]
        )
        let info = MessageInfo(with(f.message, receipts), directory: directory)
        #expect(info.read.map(\.person) == [early, late])
        #expect(info.read.map(\.readAt) == [noon, noon.addingTimeInterval(60)])
        #expect(Set(info.delivered.map(\.person)) == [holding, silent])
        #expect(info.delivered.first { $0.person == silent }?.sharesReceipts == false)
        #expect(info.delivered.first { $0.person == holding }?.sharesReceipts == true)
        #expect(info.waiting.map(\.person) == [away])
        #expect(info.read.first?.name == directory.name(of: early))
    }

    @Test func someoneWithReceiptsOffWhoHasNotGotItYetIsStillListed() async throws {
        let f = await sent { fake, _ in group(fake) }
        let silent = f.people[0].id
        let info = MessageInfo(with(f.message, MessageReceipts(unshared: [silent])), directory: f.fake.burrow.friends.directory)
        #expect(info.waiting.map(\.person) == [silent])
        #expect(info.waiting.first?.sharesReceipts == false)
    }
}
