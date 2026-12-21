import Foundation
import PotooInterface

/// Where a keyboard's or a controller's focus is on Home: on the lead, whose games left and right
/// go through; on the lead's settings button, under the banner beside its main button; or on a
/// game of the Continue Playing shelf below.
public enum HomeFocus: Hashable, Sendable {
    case lead
    case settings
    case shelf(TitleID)

    /// Where focus is after a move, and which game the lead shows then. Moves stop at the ends
    /// of a row rather than wrapping around, and a move with nowhere to go changes nothing.
    public func moved(_ direction: GridDirection, chosen: TitleID?, lead: [TitleID], shelf: [TitleID]) -> (focus: HomeFocus, chosen: TitleID?) {
        let focus = placed(lead: lead, shelf: shelf)
        switch (focus, direction) {
        case (.lead, .left), (.lead, .right):
            let index = lead.firstIndex { $0 == chosen }
            let moved = GridSelection.moved(from: index, direction, columns: lead.count, count: lead.count)
            return (focus, moved.map { lead[$0] } ?? chosen)
        case (.lead, .down):
            return (.settings, chosen)
        case (.settings, .up), (.settings, .left):
            return (.lead, chosen)
        case (.settings, .down):
            return (shelf.first.map(HomeFocus.shelf) ?? focus, chosen)
        case (.shelf, .up):
            return (lead.isEmpty ? focus : .settings, chosen)
        case (.shelf(let title), .left), (.shelf(let title), .right):
            let moved = GridSelection.moved(from: shelf.firstIndex(of: title), direction, columns: shelf.count, count: shelf.count)
            return (moved.map { .shelf(shelf[$0]) } ?? focus, chosen)
        default:
            return (focus, chosen)
        }
    }

    /// The same place once Home's rows have changed: a game gone from the shelf hands focus to the
    /// shelf's first game, and to the lead when the shelf is empty; with no lead, focus is on the shelf.
    public func placed(lead: [TitleID], shelf: [TitleID]) -> HomeFocus {
        switch self {
        case .lead, .settings:
            if lead.isEmpty, let first = shelf.first { return .shelf(first) }
            return self
        case .shelf(let title):
            if shelf.contains(title) { return self }
            if let first = shelf.first { return .shelf(first) }
            return .lead
        }
    }
}
