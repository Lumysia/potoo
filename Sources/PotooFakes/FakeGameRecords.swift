import Foundation
import PotooInterface

/// Boards held in memory: `boards` is what the person and their friends have, `stored` the
/// person's own records.
public actor FakeGameRecords: GameRecords {
    private let me: PersonID
    private var boards: [TitleID: [ScoreBoard]]
    private var stored: [TitleID: StoredGameRecords]
    private let hub = EventHub<TitleID>()

    public init(me: PersonID, boards: [TitleID: [ScoreBoard]] = [:], stored: [TitleID: StoredGameRecords] = [:]) {
        self.me = me
        self.boards = boards
        self.stored = stored
    }

    public func boards(of title: TitleID) -> [ScoreBoard] { boards[title] ?? [] }

    public func stored(of title: TitleID) -> StoredGameRecords? { stored[title] }

    public func delete(of title: TitleID) async throws(Reason) {
        stored[title] = nil
        boards[title] = boards(of: title).map { board in
            var board = board
            board.scores.removeAll { $0.person == me }
            return board
        }.filter { !$0.scores.isEmpty || $0.label != nil }
        hub.send(title)
    }

    public func label(_ board: ScoreBoard.ID, of title: TitleID, name: String?, order: ScoreOrder?) async throws(Reason) {
        guard let index = boards(of: title).firstIndex(where: { $0.id == board }) else { throw .notFound }
        let isLabelled = name != nil || order != nil
        boards[title]?[index].label = isLabelled ? BoardLabel(title: title, board: board, name: name, order: order) : nil
        boards[title]?[index].labelledBy = isLabelled ? me : nil
        hub.send(title)
    }

    public nonisolated func changes() -> AsyncStream<TitleID> { hub.subscribe() }
}
