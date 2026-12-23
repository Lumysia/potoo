import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1))) struct ScoresModelTests {
    private let title = FakeSamples.lanternValley.title
    private let me = FakeScenario.player, friend = FakeScenario.friend

    private func model(_ boards: [ScoreBoard]) async throws -> (ScoresModel, AppServices) {
        var services = TestWorld.services(on: try await FakeScenario.preview().device)
        services.records = FakeGameRecords(me: me, boards: [title: boards], stored: [title: StoredGameRecords(count: 1, bytes: 10, changed: nil)])
        return (ScoresModel(title: title, services: services), services)
    }

    @Test func hidingScoresEmptiesTheBoardsUntilTheyAreShownAgain() async throws {
        let (model, services) = try await model([ScoreBoard(id: "1", gameName: "1", scores: [BoardScore(person: me, value: 5)])])
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { model.isLoaded }
        #expect(model.boards.count == 1)
        try await services.settings.set(GameRecordSettings.showScores, to: .bool(false), layer: .person, for: title)
        try await eventually { model.boards.isEmpty }
        try await services.settings.set(GameRecordSettings.showScores, to: .bool(true), layer: .person, for: title)
        try await eventually { !model.boards.isEmpty }
    }

    @Test func aBoardIsNamedAndUnnamed() async throws {
        let (model, _) = try await model([ScoreBoard(id: "1", gameName: "1", scores: [BoardScore(person: friend, value: 5)])])
        await model.reload()
        await model.label(model.boards[0], name: "  Sprint ", order: .highestFirst)
        #expect(model.boards[0].label?.name == "Sprint" && model.boards[0].labelledBy == me)
        #expect(model.boards[0].label?.order == nil, "the order nobody changed isn't set by anyone")
        await model.label(model.boards[0], name: "", order: .highestFirst)
        #expect(model.boards[0].label == nil)
    }

    @Test func theCardLeavesOutBoardsNobodyHasAScoreOn() async throws {
        let empty = ScoreBoard(id: "2", gameName: "2", label: BoardLabel(title: title, board: "2", name: "Puzzle", order: nil), labelledBy: me, scores: [])
        let (model, _) = try await model([ScoreBoard(id: "1", gameName: "1", scores: [BoardScore(person: me, value: 5)]), empty])
        await model.reload()
        #expect(model.boards.count == 2)
        #expect(model.played.map(\.id) == ["1"])
    }

    @Test func equalScoresShareAPlace() {
        let board = ScoreBoard(id: "1", gameName: "1", scores: [("a", 9), ("b", 7), ("c", 7), ("d", 1)].map { BoardScore(person: PersonRef($0.0), value: Int64($0.1)) })
        #expect(board.ranked.map(\.rank) == [1, 2, 2, 4])
    }

    @Test func deletingTheRecordsOfAGameTakesThemOffItsPage() async throws {
        let (_, services) = try await model([])
        let options = InstallOptionsModel(title: title, services: services)
        await options.load()
        #expect(options.records?.count == 1)
        await options.deleteRecords()
        #expect(options.records == nil)
    }
}
