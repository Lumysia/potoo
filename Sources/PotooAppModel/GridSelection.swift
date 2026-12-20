import Foundation

public enum GridDirection: Sendable, CaseIterable {
    case left, right, up, down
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
}
