import Foundation
import Observation
import PotooInterface

@Observable
public final class ScoresModel {
    public let title: TitleID
    public private(set) var boards: [ScoreBoard] = []
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let records: any GameRecords
    private let settings: any SettingsStore

    public init(title: TitleID, services: AppServices) {
        self.title = title
        records = services.records
        settings = services.settings
    }

    public var played: [ScoreBoard] { boards.filter(\.isPlayed) }
    public var others: [ScoreBoard] { boards.filter { !$0.isPlayed } }

    public func follow() async {
        let changed = records.changes()
        let set = settings.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await title in changed where title == self.title { await self.reload() } }
            group.addTask { for await setting in set where setting == GameRecordSettings.showScores { await self.reload() } }
        }
    }

    public func reload() async {
        let shown = await settings.isOn(GameRecordSettings.showScores, for: title, otherwise: true)
        boards = shown ? await records.boards(of: title) : []
        isLoaded = true
    }

    public func label(_ board: ScoreBoard, name: String, order: ScoreOrder, unit: ScoreUnit) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let changesOrder = board.gameOrder == nil && (order != .highestFirst || board.label?.order != nil)
        failure = await attempt {
            try await self.records.label(board.id, of: self.title, name: name.isEmpty ? nil : name, order: changesOrder ? order : nil, unit: unit == .number ? nil : unit)
        }
        await reload()
    }
}
