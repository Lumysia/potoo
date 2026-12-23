import Foundation
@testable import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct GamesLocationModelTests {
    static let noor = PlayersModelTests.noor
    static let drive = URL(fileURLWithPath: "/Volumes/Big Drive", isDirectory: true)

    @Test func choosingAFolderMovesTheGamesAtOnceAndOpensThePlayersPartWhereItWas() async throws {
        let games = FakeGamesStorage()
        let stacks = TestStacks(players: [Self.noor], games: games)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        model.app?.section = .activity
        let location = model.gamesLocation
        await location.choose(Self.drive)
        #expect(location.failure == nil)
        #expect(!location.isMoving)
        #expect(await games.moves == [Self.drive])
        #expect(location.location?.folder == Self.drive.appendingPathComponent("Potoo Games", isDirectory: true))
        #expect(location.location?.volumeName == "Big Drive")
        #expect(await stacks.closeCount == 1)
        #expect(await stacks.restCount == 1)
        #expect(await stacks.openCount == 2)
        #expect(model.active?.id == Self.noor.id)
        #expect(model.app?.section == .activity)

        await location.choose(Self.drive)
        #expect(location.failure == nil)
        #expect(await games.moves == [Self.drive])
        #expect(await stacks.closeCount == 1)
    }

    @Test func aRunningGameKeepsTheGamesWhereTheyAre() async throws {
        let games = FakeGamesStorage()
        let stacks = TestStacks(players: [Self.noor], games: games)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        let device = try #require(await stacks.device(of: Self.noor.id))
        _ = try await device.sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        await model.gamesLocation.choose(Self.drive)
        #expect(model.gamesLocation.failure == .gameRunning)
        #expect(await games.moves.isEmpty)
        #expect(await stacks.closeCount == 0)
    }

    @Test func aRefusedMoveSaysWhyAndChangesNothing() async throws {
        let games = FakeGamesStorage()
        let refusal = Reason.gamesLocationNoHardLinks.with(["volume": "Card"])
        await games.refuse(with: refusal)
        let stacks = TestStacks(players: [Self.noor], games: games)
        let model = PlayersModel(stacks: stacks)
        await model.start()
        await model.gamesLocation.choose(Self.drive)
        #expect(model.gamesLocation.failure == refusal)
        #expect(await games.moves.isEmpty)
        #expect(await stacks.closeCount == 0)
    }

    @Test func aMoveWithNothingToCarryItOutSaysSo() async throws {
        let games = FakeGamesStorage()
        let location = GamesLocationModel(storage: games)
        await location.choose(Self.drive)
        #expect(location.failure?.code == Reason.unexpected.code)
        #expect(await games.moves.isEmpty)
    }
}
