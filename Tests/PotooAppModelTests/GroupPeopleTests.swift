import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GroupPeopleTests {
    @Test func someoneInTheGroupIsNamedWhetherOrNotTheyAreAFriendAndByShortCodeUntilTheirNameArrives() async throws {
        let fake = FakeBurrow()
        let directory = fake.burrow.friends.directory
        let group = Scope.group(try #require(directory.myGroups.first).id)
        let sol = try #require(directory.people.values.first { $0.relation == .none })
        let mira = try #require(directory.people.values.first { $0.profile.name == "Mira" })
        let newcomer = FakeScenario.fresh("x").me
        let view = await fake.burrow.conversations.open(group)
        #expect(view.senderName(of: fake.receive(.text("Hi"), from: sol.id, in: group)).ofOther == "Sol")
        #expect(fake.burrow.conversations.list.items.first { $0.id == group }?.lastSender?.ofOther == "Sol")
        #expect(view.senderName(of: fake.receive(.text("Hi"), from: mira.id, in: group)).ofOther == "Mira")
        #expect(view.senderName(of: fake.receive(.text("Hi"), from: newcomer, in: group)).ofOther == newcomer.shortCode)
        #expect(view.senderName(of: fake.receive(.text("Hi"), from: fake.me, in: group)).ofOther == nil)
    }

    @Test func onlyAFriendsPresenceIsShown() throws {
        var person = Person(id: FakeScenario.fresh("x").me, profile: Profile(name: "Ines"), relation: .friend, presence: .online(nil))
        #expect(person.sharedPresence == .online(nil))
        for relation in [Relation.none, .requestSent, .requestReceived, .blocked] {
            person.relation = relation
            #expect(person.sharedPresence == nil)
        }
    }
}
