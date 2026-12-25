import Foundation
import PotooInterface

public enum HomeFocus: Hashable, Sendable {
    case lead
    case details
    case shelf(TitleID)

    public func moved(_ direction: GridDirection, chosen: TitleID?, lead: [TitleID], shelf: [TitleID]) -> (focus: HomeFocus, chosen: TitleID?) {
        let focus = placed(lead: lead, shelf: shelf)
        switch (focus, direction) {
        case (.lead, .left), (.lead, .right):
            let index = lead.firstIndex { $0 == chosen }
            let moved = GridSelection.moved(from: index, direction, columns: lead.count, count: lead.count)
            return (focus, moved.map { lead[$0] } ?? chosen)
        case (.lead, .down):
            return (.details, chosen)
        case (.details, .up), (.details, .left):
            return (.lead, chosen)
        case (.details, .down):
            return (shelf.first.map(HomeFocus.shelf) ?? focus, chosen)
        case (.shelf, .up):
            return (lead.isEmpty ? focus : .details, chosen)
        case (.shelf(let title), .left), (.shelf(let title), .right):
            let moved = GridSelection.moved(from: shelf.firstIndex(of: title), direction, columns: shelf.count, count: shelf.count)
            return (moved.map { .shelf(shelf[$0]) } ?? focus, chosen)
        default:
            return (focus, chosen)
        }
    }

    public func placed(lead: [TitleID], shelf: [TitleID]) -> HomeFocus {
        switch self {
        case .lead, .details:
            if lead.isEmpty, let first = shelf.first { return .shelf(first) }
            return self
        case .shelf(let title):
            if shelf.contains(title) { return self }
            if let first = shelf.first { return .shelf(first) }
            return .lead
        }
    }
}
