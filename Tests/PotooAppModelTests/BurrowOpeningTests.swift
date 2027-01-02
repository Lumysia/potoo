import BurrowCore
import BurrowFake
import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

/// The app while an online player's Burrow takes its time.
@Suite(.timeLimit(.minutes(1)))
struct BurrowOpeningTests {
    private final class Door {
        private let results: AsyncStream<Result<Opened, Reason>>
        private let result: AsyncStream<Result<Opened, Reason>>.Continuation
        private(set) var tries = 0

        init() {
            (results, result) = AsyncStream.makeStream()
        }

        func answer(_ next: Result<Opened, Reason>) { result.yield(next) }

        func opening() -> BurrowOpening {
            BurrowOpening { () async throws(Reason) in
                self.tries += 1
                for await next in self.results { return try next.get() }
                throw .cancelled
            }
        }
    }

    private static let player = PlayersModelTests.noor
    private static let offline = LaunchRequest(title: FakeSamples.lanternValley.title, offline: true)

    private func started(_ door: Door, adjusting adjust: @escaping @MainActor @Sendable (inout AppServices) -> Void = { _ in }) async throws -> (PlayersModel, AppModel, TestStacks) {
        let stacks = TestStacks(players: [Self.player], adjusting: { services in
            services.burrow = door.opening()
            adjust(&services)
        })
        let model = PlayersModel(stacks: stacks)
        await model.start()
        return (model, try #require(model.app), stacks)
    }

    @Test func theGamesShowWhileTheIdentityStillOpens() async throws {
        let door = Door()
        let (_, app, _) = try await started(door)
        await app.library.reload()
        #expect(!app.library.games.isEmpty)
        #expect(!app.identity.isSettled)
        app.identity.begin()
        #expect(app.identity.step == nil)
        door.answer(.success(FakeBurrow.open()))
        await app.identity.settled()
        #expect(app.identity.isOnline)
    }

    @Test func aLinkToAFriendOpensOnceTheIdentityHas() async throws {
        let door = Door()
        let (_, app, _) = try await started(door)
        app.open(.devices)
        #expect(app.section == .friends)
        #expect(app.presented == nil)
        door.answer(.success(FakeBurrow.open()))
        try await eventually { app.presented == .devices }
    }

    @Test func anIdentityThatCannotOpenLeavesTheGamesAndCanBeTriedAgain() async throws {
        let door = Door()
        let (model, app, _) = try await started(door)
        app.open(.devices)
        door.answer(.failure(.offline))
        await app.identity.settled()
        #expect(model.app === app)
        #expect(app.identity.openingFailure == .offline)
        #expect(app.presented == nil)
        door.answer(.success(FakeBurrow.open()))
        await app.identity.openAgain()
        #expect(app.identity.openingFailure == nil)
        try await eventually { app.presented == .devices }
        #expect(door.tries == 2)
    }

    @Test func aSyncingPlayersGameWaitsInSightAndStartsByItself() async throws {
        let door = Door()
        let (_, app, _) = try await started(door)
        let starting = Task { await app.play.start(Self.offline) }
        try await eventually { app.presented == .identityOpening }
        #expect(app.identity.canGoOn)
        #expect(await app.services.sessions.current() == nil)
        door.answer(.failure(.offline))
        try await eventually { app.identity.openingFailure == .offline }
        #expect(app.presented == .identityOpening)
        door.answer(.success(FakeBurrow.open()))
        await app.identity.openAgain()
        await starting.value
        #expect(app.presented != .identityOpening)
        #expect(app.play.failure == nil)
        #expect(await app.services.sessions.current()?.title == Self.offline.title)
    }

    @Test func aWaitingGameCanStartWithoutTheIdentityOrNotAtAll() async throws {
        let (_, app, _) = try await started(Door())
        let given = Task { await app.play.start(Self.offline) }
        try await eventually { app.presented == .identityOpening }
        app.dismiss(.identityOpening)
        await given.value
        #expect(await app.services.sessions.current() == nil)
        let starting = Task { await app.play.start(Self.offline) }
        try await eventually { app.presented == .identityOpening }
        app.identity.stopWaiting(goingOn: true)
        await starting.value
        #expect(await app.services.sessions.current()?.title == Self.offline.title)
    }

    @Test(arguments: [nil, SaveSyncChoice.thisDevice]) func aGameStartsAtOnceWhenSavesDoNotSync(_ choice: SaveSyncChoice?) async throws {
        let (_, app, _) = try await started(Door()) { $0.saveSync = FakeSaveSync(SaveSyncState(choice: choice, offersICloud: true)) }
        await app.play.start(Self.offline)
        #expect(app.play.failure == nil)
        #expect(await app.services.sessions.current()?.title == Self.offline.title)
        #expect(!app.identity.isSettled)
    }

    @Test func aReplyOutlivesAFailedOpening() async throws {
        let door = Door()
        let notifier = FakeNotifier()
        _ = await notifier.askPermission()
        let (_, app, _) = try await started(door) { $0.system.notifier = notifier }
        app.notices.wording = { _ in NoticeText(title: "", body: "") }
        let fake = FakeBurrow()
        let friend = try #require(fake.burrow.friends.directory.friends.first)
        door.answer(.failure(.offline))
        await app.answer(.reply("On my way"), link: AppRoute.chat(PersonRef(friend.id)).url, action: nil, overGame: false)
        #expect(await notifier.posted.contains { $0.kind == .unsent })
        try await eventually { app.presented == .identityOpening }
        door.answer(.success(.ready(fake.burrow)))
        await app.identity.openAgain()
        try await eventually { fake.burrow.conversations.list.summaries[.pair(friend.id)]?.last?.content == .text("On my way") }
    }

    @Test func aMacKeepsOpeningAtLoginWhileTheIdentityOpens() async throws {
        let door = Door()
        let standby = FakeStandby()
        try await standby.setOpensAtLogin(true)
        let (_, app, _) = try await started(door) { $0.system.standby = standby }
        await app.services.settings.register([OwnRinging.definition], from: "notifications", for: nil)
        try await app.services.settings.set(OwnRinging.setting, to: .bool(true), layer: .device, for: nil)
        let following = Task { await app.notices.follow() }
        defer { following.cancel() }
        for _ in 0..<200 { await Task.yield() }
        #expect(await standby.loginItem() == .on)
        door.answer(.success(FakeBurrow.open()))
        try await eventually { app.ringing.isOn }
        #expect(await standby.loginItem() == .on)
    }

    @Test func aPlayerWhoseIdentityCannotOpenCanStillBeRemoved() async throws {
        let door = Door()
        let stacks = TestStacks(players: [PlayersModelTests.ines, Self.player], adjusting: { services in
            if services.player == Self.player.id { services.burrow = door.opening() }
        })
        try await stacks.players.activate(Self.player.id)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        door.answer(.failure(.offline))
        await model.remove(Self.player.id, for: "test")
        #expect(model.failure == nil)
        #expect(await stacks.forgotten == [Self.player.id])
        #expect(model.players.map(\.id) == [PlayersModelTests.ines.id])
    }

    @Test func closingWaitsForWhatStillOpensAndTriesNothingMore() async {
        let door = Door()
        let opening = door.opening()
        let ending = Task { await opening.end() }
        for _ in 0..<20 { await Task.yield() }
        door.answer(.failure(.offline))
        await ending.value
        await opening.tryAgain()
        #expect(opening.failure == .offline)
        #expect(door.tries == 1)
    }
}
