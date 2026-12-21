import Foundation

/// What a key or a game controller button asks the screen in front to do. A keyboard and a
/// controller say the same things, so every screen answers both with one handler.
public enum InputCommand: Hashable, Sendable {
    case move(GridDirection)
    case activate
    case back
    case menu
    case previousSection
    case nextSection
}

/// How far above the window's own screens something taking commands lies: a sheet one above
/// what presented it, an alert above every sheet, the in-game menu above the game.
public enum InputLayer {
    public static let window = 0
    public static let alert = 50
    public static let overlay = 100
}

/// The screens that take commands from a game controller, in the order they get to answer one.
/// Only those in the topmost layer answer, so nothing behind a sheet moves; among them the one
/// that came last asks first, and a fallback (what a whole sheet does, such as closing or
/// confirming it) only after everything else in its layer. While a game is in front only layers
/// from `minimumLayer` answer.
public struct CommandTargets<ID: Hashable & Sendable>: Sendable {
    private struct Entry: Sendable {
        let id: ID
        let layer: Int
        let isFallback: Bool
        let order: Int
    }

    private var entries: [Entry] = []
    private var counter = 0

    public init() {}

    public mutating func add(_ id: ID, layer: Int, isFallback: Bool = false) {
        remove(id)
        counter += 1
        entries.append(Entry(id: id, layer: layer, isFallback: isFallback, order: counter))
    }

    public mutating func remove(_ id: ID) {
        entries.removeAll { $0.id == id }
    }

    /// The layer whose screens answer: the topmost from `minimumLayer` up.
    public func topLayer(from minimumLayer: Int = InputLayer.window) -> Int? {
        entries.map(\.layer).filter { $0 >= minimumLayer }.max()
    }

    public func answering(from minimumLayer: Int = InputLayer.window) -> [ID] {
        guard let top = topLayer(from: minimumLayer) else { return [] }
        return entries.filter { $0.layer == top }
            .sorted { ($0.isFallback ? 0 : 1, $0.order) > ($1.isFallback ? 0 : 1, $1.order) }
            .map(\.id)
    }
}

extension AppSection {
    /// The tab `step` places along from this one, staying at the first or last at the ends.
    public func neighbour(_ step: Int) -> AppSection {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[min(all.count - 1, max(0, index + step))]
    }
}
