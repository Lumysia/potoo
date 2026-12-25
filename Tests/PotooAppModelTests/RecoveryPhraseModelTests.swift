import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct RecoveryPhraseModelTests {
    private func open(isMain: Bool = true) async throws -> (app: AppModel, owner: FakeOwnerCheck) {
        let device = try await FakeScenario.standard(deviceClass: .mac).device
        let app = AppModel(services: TestWorld.services(on: device))
        if isMain {
            let identity = try #require(app.identity.burrow).identity
            try await identity.handOverKeeper(to: identity.thisDevice)
            try await eventually { app.recoveryPhrase.isOffered }
        }
        return (app, device.owner)
    }

    @Test func theMainDeviceShowsThePhraseOnceItsOwnerIsConfirmed() async throws {
        let (app, owner) = try await open()
        let model = app.recoveryPhrase
        await model.show(for: "test")
        #expect(await owner.asked == 1)
        #expect(model.words == (try await app.identity.burrow?.identity.recoveryPhrase().words))
        model.hide()
        #expect(model.words == nil)
        await model.show(for: "test")
        #expect(await owner.asked == 2)
    }

    @Test func nothingShowsWithoutTheOwner() async throws {
        let (app, owner) = try await open()
        let model = app.recoveryPhrase
        await owner.setAnswer(.fails(.cancelled))
        await model.show(for: "test")
        #expect(model.words == nil)
        #expect(model.failure == nil)
        await owner.setAnswer(.fails(.devicePasscodeNeeded))
        await model.show(for: "test")
        #expect(model.words == nil)
        #expect(model.failure == .devicePasscodeNeeded)
    }

    @Test func leavingWhileTheOwnerIsAskedShowsNothingLater() async throws {
        let (app, owner) = try await open()
        let model = app.recoveryPhrase
        await owner.setAnswer(.waits)
        let showing = Task { await model.show(for: "test") }
        try await eventually { await owner.asked == 1 }
        model.stopAsking()
        await owner.setAnswer(.passes)
        await showing.value
        #expect(model.words == nil)
        #expect(model.failure == nil)
        await model.show(for: "test")
        #expect(model.words?.count == 24)
    }

    @Test func aDeviceThatIsNotTheMainOneDoesNotOfferIt() async throws {
        let (app, owner) = try await open(isMain: false)
        #expect(!app.recoveryPhrase.isOffered)
        await app.recoveryPhrase.show(for: "test")
        #expect(app.recoveryPhrase.words == nil)
        #expect(await owner.asked == 0)
    }
}
