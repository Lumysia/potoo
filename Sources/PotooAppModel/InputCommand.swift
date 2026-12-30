import Foundation

public enum InputCommand: Hashable, Sendable {
    case move(GridDirection)
    case activate
    case back
    case menu
    case previousSection
    case nextSection
}

public enum InputLayer {
    public static let window = 0
    public static let alert = 50
    public static let overlay = 100
}

public struct CommandTargets<ID: Hashable & Sendable>: Sendable {
    private struct Entry: Sendable {
        let id: ID
        let layer: Int
        let rank: Int
        let order: Int
    }

    private var entries: [Entry] = []
    private var counter = 0

    public init() {}

    /// A fallback answers what nothing else took, and the last one what no fallback took either.
    public mutating func add(_ id: ID, layer: Int, isFallback: Bool = false, isLast: Bool = false) {
        remove(id)
        counter += 1
        entries.append(Entry(id: id, layer: layer, rank: isLast ? 0 : isFallback ? 1 : 2, order: counter))
    }

    public mutating func remove(_ id: ID) {
        entries.removeAll { $0.id == id }
    }

    public func topLayer(from minimumLayer: Int = InputLayer.window) -> Int? {
        entries.map(\.layer).filter { $0 >= minimumLayer }.max()
    }

    public func answering(from minimumLayer: Int = InputLayer.window) -> [ID] {
        guard let top = topLayer(from: minimumLayer) else { return [] }
        return entries.filter { $0.layer == top }
            .sorted { ($0.rank, $0.order) > ($1.rank, $1.order) }
            .map(\.id)
    }
}

extension AppSection {
    public func neighbour(_ step: Int) -> AppSection {
        ControllerAdjust.neighbour(of: self, in: Array(Self.allCases), step)
    }
}
