import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestWorld
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FriendsPlayingTests {
    @Test func aFriendsPlayingStatusShowsOnTheirRowAndPageUntilWithdrawn() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let friend = fake.requestFriendship(from: Profile(name: "Juno"))
        try await fake.burrow.friends.accept(friend)
        let friends = app.friends(on: fake.burrow)
        let profile = app.profile(of: PotooInterface.PersonID(friend.description), on: fake.burrow)
        let phone = PeerDevice(person: friend, device: try #require(DeviceID(friend.description)))
        let kind = StatusKind<PlayingStatus>(PlayingStatus.self)
        let older = PlayingStatus(title: "0100aaaa00010000", gameName: "Lantern Valley", since: Date(timeIntervalSinceNow: -600))
        let newer = PlayingStatus(title: "0100bbbb00010000", gameName: "Harbor Racers", since: Date(timeIntervalSinceNow: -60))

        try fake.setStatus(older, in: kind, from: phone)
        try fake.setStatus(newer, key: "tablet", in: kind, from: phone)
        try fake.setStatus(older, in: kind, from: PeerDevice(person: fake.burrow.identity.me, device: try #require(DeviceID(fake.burrow.identity.me.description))))
        try await eventually { friends.sections.first?.status == .playing }
        let row = try #require(friends.sections.first?.rows.first)
        #expect(row.playing?.gameName == "Harbor Racers")
        #expect(profile.playing?.gameName == "Harbor Racers")
        #expect(app.playing(on: fake.burrow).statuses.count == 1)

        try fake.setStatus(nil, in: kind, from: phone)
        try fake.setStatus(nil, key: "tablet", in: kind, from: phone)
        try await eventually { friends.sections.first?.status != .playing }
        #expect(profile.playing == nil)
    }
}
