import Foundation

public enum GridDirection: Sendable, CaseIterable {
    case left, right, up, down

    public var opposite: GridDirection {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }
}

public enum GridSelection {
    public static func moved(from index: Int?, _ direction: GridDirection, columns: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return 0 }
        let columns = max(1, columns)
        switch direction {
        case .left:
            return max(0, index - 1)
        case .right:
            return min(count - 1, index + 1)
        case .up:
            return index >= columns ? index - columns : index
        case .down:
            if index + columns < count { return index + columns }
            let lastRow = (count - 1) / columns * columns
            return index < lastRow ? count - 1 : index
        }
    }

    /// Moves through rows of items laid out in sections one under another, each `columns` wide
    /// (a list is one column): left and right stay inside a section, up from a section's first row
    /// goes to the same column of the last row above, and down from its last row to the same
    /// column of the first row below. With nothing selected, or the selection gone, it starts at
    /// the first item.
    public static func moved<ID: Hashable>(from id: ID?, _ direction: GridDirection, columns: Int, sections: [[ID]]) -> ID? {
        let sections = sections.filter { !$0.isEmpty }
        guard let first = sections.first?.first else { return nil }
        guard let id, let section = sections.firstIndex(where: { $0.contains(id) }), let index = sections[section].firstIndex(of: id) else { return first }
        let columns = max(1, columns)
        let items = sections[section]
        let moved = Self.moved(from: index, direction, columns: columns, count: items.count) ?? index
        if moved != index { return items[moved] }
        switch direction {
        case .up where section > 0:
            let above = sections[section - 1]
            let lastRow = (above.count - 1) / columns * columns
            return above[min(lastRow + index % columns, above.count - 1)]
        case .down where section < sections.count - 1:
            let below = sections[section + 1]
            return below[min(index % columns, below.count - 1)]
        default:
            return id
        }
    }
}
