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
struct FriendsActivityTests {
    @Test func gamesFriendsPlayedThisWeekAreCountedOncePerFriend() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let juno = fake.requestFriendship(from: Profile(name: "Juno"))
        try await fake.burrow.friends.accept(juno)
        let mika = fake.requestFriendship(from: Profile(name: "Mika"))
        try await fake.burrow.friends.accept(mika)
        try await fake.burrow.data.register(DataKinds.all)
        let kind = GrowingSet<FriendActivity>(FriendActivity.self)
        let now = Date.now
        func started(_ id: String, _ title: TitleID, _ name: String, daysAgo: Double) -> FriendActivity {
            FriendActivity(id: id, kind: .startedPlaying, title: title, gameName: name, at: now.addingTimeInterval(-daysAgo * 86_400))
        }
        try fake.share([
            started("j1", "0100aaaa00010000", "Lantern Valley", daysAgo: 1),
            started("j2", "0100aaaa00010000", "Lantern Valley", daysAgo: 3),
            started("j3", "0100cccc00010000", "Old Quest", daysAgo: 9),
        ], in: kind, from: juno)
        let activity = app.friendsActivity(on: fake.burrow)
        let following = Task { await activity.follow() }
        defer { following.cancel() }
        try await eventually { activity.playedThisWeek(now: now).count == 1 }

        try fake.share([
            started("m1", "0100aaaa00010000", "Lantern Valley", daysAgo: 2),
            started("m2", "0100bbbb00010000", "Harbor Racers", daysAgo: 0.5),
        ], in: kind, from: mika)
        try await eventually { activity.playedThisWeek(now: now).count == 2 }
        let weekly = activity.playedThisWeek(now: now)
        #expect(weekly.map(\.gameName) == ["Lantern Valley", "Harbor Racers"])
        #expect(weekly.first?.friends == [juno, mika])
        #expect(weekly.last?.friends == [mika])
    }

    @Test func aFriendPlayingNowIsListedWithTheirGame() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let juno = fake.requestFriendship(from: Profile(name: "Juno"))
        try await fake.burrow.friends.accept(juno)
        let activity = app.friendsActivity(on: fake.burrow)
        #expect(activity.playingNow.isEmpty)
        let phone = PeerDevice(person: juno, device: try #require(DeviceID(juno.description)))
        try fake.setStatus(PlayingStatus(title: "0100bbbb00010000", gameName: "Harbor Racers", since: .now), in: StatusKind<PlayingStatus>(PlayingStatus.self), from: phone)
        try await eventually { !activity.playingNow.isEmpty }
        let now = try #require(activity.playingNow.first)
        #expect(now.person.id == juno)
        #expect(now.gameName == "Harbor Racers")
        #expect(!now.canJoin)
    }
}
