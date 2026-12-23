import Foundation

/// Where a game controller's focus is among a page's buttons and rows, found by where they sit
/// on screen, so the d-pad goes the way it points whatever the layout. Focus starts on the
/// default item, else the first on screen outside the bars (a sheet's Cancel or Done), which are
/// reached by moving to them. A layout that waits to be entered (a page's toolbar, the pane beside
/// a list) holds no focus until `enter` and again after `leave`.
public struct FocusLayout<ID: Hashable> {
    public private(set) var focused: ID?

    private struct Item {
        var frame: CGRect = .zero
        var isShown = false
        var isDefault = false
        var isInBar = false
        var isEnabled = true
    }

    private var items: [ID: Item] = [:]
    private var wasMoved = false
    private var isEntered: Bool

    /// Whether the layout holds focus only once it is entered. A pane shown alone, as the list
    /// beside it gives way on a narrow screen, stops waiting and takes focus at once.
    public var waitsToBeEntered: Bool {
        didSet {
            guard waitsToBeEntered != oldValue else { return }
            isEntered = !waitsToBeEntered
            wasMoved = false
            place()
        }
    }

    public init(waitsToBeEntered: Bool = false) {
        self.waitsToBeEntered = waitsToBeEntered
        isEntered = !waitsToBeEntered
    }

    public mutating func add(_ id: ID, isDefault: Bool = false, isInBar: Bool = false, isEnabled: Bool = true) {
        items[id, default: Item()].isShown = true
        items[id]?.isDefault = isDefault
        items[id]?.isInBar = isInBar
        items[id]?.isEnabled = isEnabled
        place()
    }

    public mutating func setEnabled(_ id: ID, _ isEnabled: Bool) {
        items[id]?.isEnabled = isEnabled
        place()
    }

    public mutating func setFrame(_ id: ID, _ frame: CGRect) {
        items[id, default: Item()].frame = frame
        if !wasMoved { place() }
    }

    public mutating func remove(_ id: ID) {
        items[id] = nil
        place()
    }

    /// Moves focus to the nearest item `direction`, saying whether there was one.
    public mutating func move(_ direction: GridDirection) -> Bool {
        guard let focused, let from = items[focused]?.frame, let next = nearest(to: from, direction) else { return false }
        wasMoved = true
        self.focused = next
        return true
    }

    /// Puts focus on where the layout starts, saying whether an item took it.
    public mutating func enter() -> Bool {
        isEntered = true
        wasMoved = false
        place()
        return focused != nil
    }

    /// Takes focus away from a layout that waits to be entered, until it is entered again.
    public mutating func leave() {
        isEntered = !waitsToBeEntered
        place()
    }

    private var reachable: [ID: Item] {
        items.filter { $0.value.isShown && $0.value.isEnabled }
    }

    /// Keeps focus on an item that can take it: the default one until the player moves, and
    /// otherwise the one first on screen, outside the bars while there is one. A layout waiting
    /// to be entered keeps none, and one entered with nothing left to focus waits again.
    private mutating func place() {
        guard isEntered else {
            focused = nil
            return
        }
        let reachable = self.reachable
        if let focused, reachable[focused] != nil, wasMoved || reachable[focused]?.isDefault == true {
            return
        }
        let start = reachable.first { $0.value.isDefault }?.key
            ?? reachable.min { Self.startsBefore($0.value, $1.value) }?.key
        if focused != start { focused = start }
        if start == nil {
            wasMoved = false
            isEntered = !waitsToBeEntered
        }
    }

    private static func startsBefore(_ a: Item, _ b: Item) -> Bool {
        guard a.isInBar == b.isInBar else { return !a.isInBar }
        return abs(a.frame.minY - b.frame.minY) > 1 ? a.frame.minY < b.frame.minY : a.frame.minX < b.frame.minX
    }

    /// The item nearest `frame` in `direction`: the least way along it, with a sideways miss
    /// counting three times as much, so a row below is found before one far to the side.
    private func nearest(to frame: CGRect, _ direction: GridDirection) -> ID? {
        var best: (id: ID, score: CGFloat)?
        for (id, item) in reachable where id != focused {
            let other = item.frame
            let along: CGFloat
            let miss: CGFloat
            switch direction {
            case .down:
                along = other.midY - frame.midY
                miss = Self.gap(frame.minX, frame.maxX, other.minX, other.maxX)
            case .up:
                along = frame.midY - other.midY
                miss = Self.gap(frame.minX, frame.maxX, other.minX, other.maxX)
            case .right:
                along = other.midX - frame.midX
                miss = Self.gap(frame.minY, frame.maxY, other.minY, other.maxY)
            case .left:
                along = frame.midX - other.midX
                miss = Self.gap(frame.minY, frame.maxY, other.minY, other.maxY)
            }
            guard along > 1 else { continue }
            let score = along + 3 * miss
            if score < best?.score ?? .infinity { best = (id, score) }
        }
        return best?.id
    }

    private static func gap(_ lower: CGFloat, _ upper: CGFloat, _ otherLower: CGFloat, _ otherUpper: CGFloat) -> CGFloat {
        max(0, max(otherLower - upper, lower - otherUpper))
    }
}
