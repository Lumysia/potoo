import Foundation
import Observation
import PotooAppModel
import PotooFakes
import PotooTestWorld
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct IdentityModelTests {
    @Test func aFreshInstallIsLocalAndAddingAGameAsksForAnIdentityFirst() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        #expect(!app.identity.isOnline)
        app.open(.addGame)
        #expect(app.identity.step == .choose)
        #expect(app.presented != .addGame)

        await app.identity.create(name: "Robin", deviceName: "Test Phone")
        guard case .saveRecoveryPhrase(let words) = app.identity.step else {
            Issue.record("Expected the recovery phrase, got \(String(describing: app.identity.step))")
            return
        }
        #expect(words.count == 24)
        #expect(app.identity.isOnline)
        #expect(app.identity.working == nil)
        #expect(!app.identity.canCancel)
        await app.identity.confirmRecoveryPhraseSaved()
        #expect(app.identity.step == nil)
        #expect(app.presented == .addGame)
    }

    @Test func aRecoveryPhraseNotSaidToBeSavedShowsAgainTheNextTime() async throws {
        let first = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        first.open(.addGame)
        await first.identity.create(name: "Robin", deviceName: "Test Phone")
        let shown = try #require(first.identity.step)
        let burrow = try #require(first.identity.burrow)

        func reopened() async throws -> AppModel {
            AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(burrow)))
        }
        let second = try await reopened()
        try await eventually { second.identity.step == shown }
        #expect(!second.identity.canCancel)
        await second.identity.confirmRecoveryPhraseSaved()
        #expect(second.identity.step == nil)

        let third = try await reopened()
        await third.identity.showUnsavedRecoveryPhrase()
        #expect(third.identity.step == nil)
    }

    @Test func wordsThatAreNoRecoveryPhraseAreSaidToBeWrong() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        app.open(.addGame)
        app.identity.showRecovery()
        await app.identity.recover(phrase: "lantern harvest lantern", deviceName: "Test Phone")
        #expect(app.identity.failure == .wrongPhrase)
        #expect(app.identity.step == .recover)
    }

    @Test func aNewMomentAndAnAddedFriendAlsoAskForAnIdentityFirst() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        app.open(.newMoment)
        #expect(app.identity.step == .choose)
        #expect(app.presented != .newMoment)
        await app.identity.create(name: "Robin", deviceName: "Test Phone")
        await app.identity.confirmRecoveryPhraseSaved()
        #expect(app.presented == .newMoment)
        #expect(app.section == .activity)
        app.open(.addFriend(nil))
        #expect(app.presented == .addFriend(nil))
        #expect(app.section == .friends)
    }

    @Test func cancellingGoesBackWithoutResuming() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        app.open(.addGame)
        app.identity.cancel()
        #expect(app.identity.step == nil)
        #expect(app.presented != .addGame)
        #expect(!app.identity.isOnline)
    }

    @Test func linkingShowsACodeThenWordsAndEndsOnline() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPad))
        app.identity.begin()
        let linking = Task { await app.identity.link(deviceName: "Test iPad") }
        try await eventually {
            if case .compareWords = app.identity.step { true } else { false }
        }
        #expect(app.identity.working == nil)
        #expect(app.identity.canCancel)
        await app.identity.confirmWords(match: true)
        await linking.value
        #expect(app.identity.working == nil)
        #expect(app.identity.isOnline)
        #expect(app.identity.step == nil)
    }

    @Test func linkingAgainRightAfterCancellingWorks() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPad))
        func comparing() -> Bool { if case .compareWords = app.identity.step { true } else { false } }
        app.identity.begin()
        let first = Task { await app.identity.link(deviceName: "Test iPad") }
        try await eventually { comparing() }
        app.identity.cancel()
        #expect(app.identity.working == nil && app.identity.step == nil)
        app.identity.begin()
        let second = Task { await app.identity.link(deviceName: "Test iPad") }
        await first.value
        try await eventually { comparing() }
        #expect(app.identity.failure == nil, "giving up isn't a failure")
        await app.identity.confirmWords(match: true)
        try await eventually { app.identity.isOnline }
        await second.value
    }

    @Test func confirmingTheWordsShowsThatTheOtherDeviceIsAwaited() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPad))
        app.identity.begin()
        let seen = Seen<Bool>()
        let watching = Task {
            for await step in Observations({ app.identity.step }) {
                if case .compareWords(_, let confirmed) = step { seen.add(confirmed) }
            }
        }
        let linking = Task { await app.identity.link(deviceName: "Test iPad") }
        try await eventually { seen.values == [false] }
        await app.identity.confirmWords(match: true)
        await linking.value
        watching.cancel()
        #expect(seen.values == [false, true])
    }

    @Test func anOnlineDeviceGoesStraightThrough() async throws {
        let app = AppModel(services: try await TestWorld.services(.standard, deviceClass: .mac))
        app.open(.addGame)
        #expect(app.identity.step == nil)
        #expect(app.presented == .addGame)
    }
}
