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

    @Test func playWaitsForTheIdentity() async throws {
        let door = Door()
        let (_, app, _) = try await started(door)
        var answered = false
        let playing = Task {
            await app.play.play(FakeSamples.lanternValley.title)
            answered = true
        }
        for _ in 0..<50 { await Task.yield() }
        #expect(!answered)
        door.answer(.success(FakeBurrow.open()))
        await playing.value
        #expect(app.play.panel != nil || app.play.failure != nil || app.play.now != nil)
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
