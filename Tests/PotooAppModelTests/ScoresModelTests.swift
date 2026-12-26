import Foundation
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
        await model.label(model.boards[0], name: "  Sprint ", order: .highestFirst, unit: .hundredths)
        #expect(model.boards[0].label?.name == "Sprint" && model.boards[0].unit == .hundredths)
        #expect(model.boards[0].label?.order == nil, "the order nobody changed isn't set by anyone")
        await model.label(model.boards[0], name: "", order: .highestFirst, unit: .number)
        #expect(model.boards[0].label == nil)
    }

    @Test func boardsNobodyPlayedAreKeptApart() async throws {
        let empty = ScoreBoard(id: "2", gameName: "2", label: BoardLabel(title: title, board: "2", name: "Puzzle"), scores: [])
        let untouched = ScoreBoard(id: "3", gameName: "3", scores: [BoardScore(person: me, value: 5, isFromSave: true)])
        let (model, _) = try await model([ScoreBoard(id: "1", gameName: "1", scores: [BoardScore(person: me, value: 5)]), empty, untouched])
        await model.reload()
        #expect(model.played.map(\.id) == ["1"])
        #expect(model.others.map(\.id) == ["2", "3"])
    }

    @Test(arguments: [(ScoreUnit.number, 9000, "9,000"), (.hundredths, 9000, "1:30.00"), (.milliseconds, 61_005, "1:01.005"), (.sixtieths, 90, "0:01.50"), (.hundredths, 360_000, "1:00:00.00")])
    func aScoreReadsAsWhatItCounts(unit: ScoreUnit, score: Int64, text: String) {
        #expect(unit.text(score, locale: Locale(identifier: "en_US")) == text)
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
