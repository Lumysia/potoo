import GRDB
import PotooInterface

public protocol OutboxItem: FetchableRecord, Sendable {
    var id: Int64 { get }
    /// Items of one lane go strictly in order, so one that can't go yet holds back only its own.
    var lane: String { get }
}

public struct OutboxTable<Item: OutboxItem>: Sendable {
    public let name: String
    let lane: String?

    public init(_ name: String, lane: String? = nil) {
        self.name = name
        self.lane = lane
    }

    func next(besides held: Set<String>, in db: Database) throws -> Item? {
        guard let lane, !held.isEmpty else {
            return held.isEmpty ? try Item.fetchOne(db, sql: "SELECT * FROM \(name) ORDER BY id LIMIT 1") : nil
        }
        let marks = databaseQuestionMarks(count: held.count)
        return try Item.fetchOne(db, sql: "SELECT * FROM \(name) WHERE \(lane) NOT IN (\(marks)) ORDER BY id LIMIT 1", arguments: StatementArguments(held))
    }

    func remove(_ item: Item, in db: Database) throws {
        try db.execute(sql: "DELETE FROM \(name) WHERE id = ?", arguments: [item.id])
    }
}
