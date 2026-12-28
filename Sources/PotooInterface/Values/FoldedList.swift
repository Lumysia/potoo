import Foundation

/// A row of a list that may be too long to show at once: an item, a heading over the items after
/// it, or a group that opens to rows of its own.
public indirect enum FoldedRow<Item> {
    case heading(FoldTitle)
    case item(Item)
    case group(FoldTitle, [FoldedRow])

    /// The items it holds, groups inside groups included.
    public var items: [Item] {
        switch self {
        case .heading: []
        case .item(let item): [item]
        case .group(_, let rows): rows.flatMap(\.items)
        }
    }
}

extension FoldedRow: Sendable where Item: Sendable {}
extension FoldedRow: Equatable where Item: Equatable {}
extension FoldedRow: Hashable where Item: Hashable {}

/// What a heading or a group is called.
public enum FoldTitle: Hashable, Sendable {
    /// A name from the data, such as a line of figures or a cheat file's section.
    case name(String)
    /// The first and the last name it reaches, as short as tells it from its neighbours.
    case letters(String, String)
    case forThisGame
    /// What no other group took.
    case others
}

/// The one way long lists are folded, on every page and in the menus a game draws.
public enum Folding {
    /// A list up to this long is shown as it is.
    public static let limit = 24
    static let fewest = 4
    static let comfortable = 20

    /// The items as they are when they fit, else in groups by name, about equally large. A group
    /// ends where the names on both sides differ earliest, near where equal parts would end.
    public static func byName<Item>(_ items: [Item], name: (Item) -> String) -> [FoldedRow<Item>] {
        guard items.count > limit else { return items.map { .item($0) } }
        let sorted = items.enumerated().map { (name: name($0.element), place: $0.offset, item: $0.element) }.sorted { left, right in
            switch left.name.localizedStandardCompare(right.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: left.place < right.place
            }
        }
        let shared = [0] + zip(sorted, sorted.dropFirst()).map { sharedStart($0.name, $1.name) }
        let ends = cuts(of: shared)
        guard ends.count > 1 else { return sorted.map { .item($0.item) } }
        var start = 0
        return ends.map { end in
            let first = sorted[start].name, last = sorted[end - 1].name
            let title = FoldTitle.letters(
                String(first.prefix((shared[start] ?? 0) + 1)),
                String(last.prefix((end < sorted.count ? shared[end] ?? 0 : 0) + 1))
            )
            defer { start = end }
            return .group(title, sorted[start..<end].map { .item($0.item) })
        }
    }

    /// The sections as groups, each folded by name when it is long itself. Sections too small for
    /// a group of their own, and items of none, share the last one.
    public static func bySection<Item>(_ items: [Item], section: (Item) -> String?, name: (Item) -> String) -> [FoldedRow<Item>] {
        var order: [String] = []
        var sections: [String: [Item]] = [:]
        for item in items {
            guard let title = section(item), !title.isEmpty else { continue }
            if sections[title] == nil { order.append(title) }
            sections[title, default: []].append(item)
        }
        let large = order.filter { (sections[$0]?.count ?? 0) >= fewest }
        let others = items.filter { item in section(item).map { !large.contains($0) } ?? true }
        guard !large.isEmpty else { return byName(others, name: name) }
        let groups = large.map { FoldedRow.group(.name($0), byName(sections[$0] ?? [], name: name)) }
        if others.count < fewest { return groups + under(.others, others.map { .item($0) }) }
        return groups + [.group(.others, byName(others, name: name))]
    }

    /// A whole list: as it is when it fits, else what `leads` first and the rest in its sections.
    public static func list<Item>(_ items: [Item], leading: (title: FoldTitle, leads: (Item) -> Bool)? = nil, section: (Item) -> String?, name: (Item) -> String) -> [FoldedRow<Item>] {
        guard items.count > limit else { return items.map { .item($0) } }
        let first = leading.map { items.filter($0.leads) } ?? []
        guard let leading, !first.isEmpty else { return opened(bySection(items, section: section, name: name)) }
        let folded = bySection(items.filter { !leading.leads($0) }, section: section, name: name)
        let rest = folded.contains { if case .group = $0 { true } else { false } } ? folded : under(.others, folded)
        if first.count > limit { return [.group(leading.title, opened(bySection(first, section: section, name: name)))] + rest }
        return [.heading(leading.title)] + first.map { .item($0) } + rest
    }

    private static func under<Item>(_ title: FoldTitle, _ rows: [FoldedRow<Item>]) -> [FoldedRow<Item>] {
        rows.isEmpty ? [] : [.heading(title)] + rows
    }

    private static func opened<Item>(_ rows: [FoldedRow<Item>]) -> [FoldedRow<Item>] {
        if rows.count == 1, case .group(_, let inside) = rows[0] { inside } else { rows }
    }

    private static func cuts(of shared: [Int?]) -> [Int] {
        let count = shared.count
        let size = max(Double(comfortable), Double(count).squareRoot())
        let groups = Int((Double(count) / size).rounded(.up))
        let part = Double(count) / Double(groups)
        var cuts: [Int] = []
        for number in 1..<groups {
            let ideal = part * Double(number)
            let earliest = (cuts.last ?? 0) + fewest
            let possible = (earliest..<max(earliest, count - fewest + 1)).filter { shared[$0] != nil }
            let near = possible.filter { abs(Double($0) - ideal) <= part / 4 }
            let cut = near.min { (shared[$0] ?? 0, abs(Double($0) - ideal)) < (shared[$1] ?? 0, abs(Double($1) - ideal)) }
                ?? possible.min { abs(Double($0) - ideal) < abs(Double($1) - ideal) }
            if let cut { cuts.append(cut) }
        }
        return cuts + [count]
    }

    private static func sharedStart(_ left: String, _ right: String) -> Int? {
        let left = left.map(plain), right = right.map(plain)
        return left == right ? nil : zip(left, right).prefix { $0 == $1 }.count
    }

    private static func plain(_ character: Character) -> String {
        String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
