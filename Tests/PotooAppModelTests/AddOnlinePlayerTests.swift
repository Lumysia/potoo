import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Synchronization
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct AddOnlinePlayerTests {
    static let ines = PlayersModelTests.ines
    static let phrase = RecoveryPhrase(String(repeating: "abandon ", count: 23) + "art")!

    func adding(_ stacks: TestStacks) async throws -> (PlayersModel, IdentityModel) {
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await model.addOnline(fallbackName: "Player 2")
        return (model, try #require(model.joining))
    }

    @Test func aNewIdentityAddsItsPlayerBesideTheOpenOne() async throws {
        let stacks = TestStacks(players: [Self.ines])
        let (model, identity) = try await adding(stacks)
        #expect(identity.step == .choose)
        #expect(identity.addsPlayer)
        #expect(model.players.count == 1, "nobody is added before the identity exists")
        await identity.create(name: "Robin", deviceName: "Test Phone")
        #expect(try await stacks.players.all().map(\.name) == ["Ines", "Robin"])
        #expect(!identity.canCancel)
        await identity.confirmRecoveryPhraseSaved()
        #expect(model.joining == nil)
        try await eventually { model.players.count == 2 }
        #expect(model.players.last?.person == identity.burrow.map { PersonRef($0.identity.me) })
        #expect(await stacks.settingUp == [model.players.last?.id])
        #expect(model.active?.id == Self.ines.id)
        #expect(await stacks.openCount == 1)
        #expect(await stacks.closeCount == 0)
        #expect(await stacks.erased.isEmpty)
        await model.play(as: try #require(model.players.last?.id))
        #expect(model.app?.identity.isOnline == true)
    }

    @Test func anIdentityFromAnotherDeviceAddsItsPlayer() async throws {
        let stacks = TestStacks(players: [Self.ines])
        let (model, identity) = try await adding(stacks)
        let linking = Task { await identity.link(deviceName: "Test Phone") }
        try await eventually { if case .compareWords = identity.step { true } else { false } }
        #expect(try await stacks.players.all().count == 1)
        await identity.confirmWords(match: true)
        await linking.value
        try await eventually { model.players.count == 2 }
        #expect(model.players.last?.isOnline == true)
        #expect(model.joining == nil)
        #expect(model.active?.id == Self.ines.id)
        #expect(await stacks.openCount == 1)
    }

    @Test func aRecoveredIdentityWithNoNameYetGetsTheFallback() async throws {
        let stacks = TestStacks(players: [Self.ines])
        let (model, identity) = try await adding(stacks)
        await identity.recover(phrase: Self.phrase.text, deviceName: "Test Phone")
        try await eventually { model.players.count == 2 }
        #expect(model.players.last?.name == "Player 2")
        #expect(model.players.last?.person == PersonRef(Self.phrase.person))
    }

    @Test func cancellingLeavesNothing() async throws {
        let stacks = TestStacks(players: [Self.ines])
        let (model, identity) = try await adding(stacks)
        let linking = Task { await identity.link(deviceName: "Test Phone") }
        try await eventually { if case .compareWords = identity.step { true } else { false } }
        identity.cancel()
        #expect(model.joining == nil)
        await linking.value
        try await eventually { await stacks.erased == [identity.player] }
        #expect(await stacks.forgotten == [identity.player])
        #expect(try await stacks.players.all().map(\.id) == [Self.ines.id])
        #expect(await stacks.openCount == 1)
        #expect(model.failure == nil)
        await model.addOnline(fallbackName: "Player 2")
        #expect(model.joining?.player != identity.player)
    }

    @Test func anIdentityOfAPlayerHereIsRefusedBeforeARecoveryGoesOnline() async throws {
        let mira = Player(id: "mira", name: "Mira", avatar: Self.ines.avatar, person: PersonRef(Self.phrase.person), slot: UserSlot(rawValue: 2)!)
        let setup = RecordingSetup()
        let stacks = TestStacks(players: [Self.ines, mira], setup: setup)
        let (_, identity) = try await adding(stacks)
        identity.showRecovery()
        await identity.recover(phrase: Self.phrase.text, deviceName: "Test Phone")
        #expect(identity.conflict?.id == mira.id)
        #expect(identity.failure == nil)
        #expect(identity.working == nil)
        #expect(setup.recoveries.withLock { $0 } == 0)
        #expect(try await stacks.players.all().count == 2)

        let own = IdentityModel(opening: BurrowOpening(.needsSetup(setup)), players: stacks.players, player: Self.ines.id)
        await own.recover(phrase: Self.phrase.text, deviceName: "Test Phone")
        #expect(own.conflict?.id == mira.id)
        #expect(setup.recoveries.withLock { $0 } == 0)
    }

    @Test func aFullDeviceTakesNoMore() async throws {
        let players = (1...Player.limit).map { Player(id: PlayerID("p\($0)"), name: "P\($0)", avatar: Self.ines.avatar, slot: UserSlot(rawValue: $0)!) }
        let stacks = TestStacks(players: players)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await model.addOnline(fallbackName: "One more")
        #expect(model.joining == nil)
        #expect(await stacks.settingUp.isEmpty)
    }
}

private final class RecordingSetup: Setup {
    let recoveries = Mutex(0)

    func create(_ profile: Profile, deviceName: String) async throws(BurrowError) -> NewIdentity { throw .notAllowed }

    func link(deviceName: String) -> any Linking { fatalError("not linked in this test") }

    func recover(_ phrase: RecoveryPhrase, deviceName: String) async throws(BurrowError) -> Burrow {
        recoveries.withLock { $0 += 1 }
        throw .unreachable
    }
}
