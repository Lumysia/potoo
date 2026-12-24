import Foundation

/// The colour of the ring around a device's picture, on the devices list, in rooms and in games.
/// Every device of a person has its own, picked from the colours players pick from.
public enum DeviceRing {
    public static let colors = PlayerAvatar.colors

    /// A device as far as ring colours go: its id, the ring it wears and when it joined, `nil`
    /// until its details have arrived.
    public struct Wearer: Hashable, Sendable {
        public var id: String
        public var color: String?
        public var joined: Date?

        public init(id: String, color: String?, joined: Date?) {
            self.id = id
            self.color = color
            self.joined = joined
        }

        func joins(before other: Wearer) -> Bool {
            let (mine, theirs) = (joined ?? .distantFuture, other.joined ?? .distantFuture)
            return mine != theirs ? mine < theirs : id < other.id
        }
    }

    /// The first colour that fewest of `taken` use, so a person's devices don't share one while
    /// an unused colour is left.
    public static func unused(besides taken: [String]) -> String {
        let counts = Dictionary(taken.map { ($0, 1) }, uniquingKeysWith: +)
        return colors.min { counts[$0, default: 0] < counts[$1, default: 0] } ?? colors[0]
    }

    /// The ring `device` should wear among a person's `others`: its own, unless a device that
    /// joined before it wears the same one while a colour is still free; then an unused one.
    /// A device whose join date hasn't arrived counts as joining last, so two devices that
    /// don't know each other's dates yet both keep their ring instead of both giving way.
    public static func settled(_ device: Wearer, among others: [Wearer]) -> String {
        let worn = others.compactMap(\.color)
        guard let own = device.color else { return unused(besides: worn) }
        let clashes = others.contains { $0.color == own && $0.joins(before: device) }
        let anyFree = colors.contains { !worn.contains($0) }
        return clashes && anyFree ? unused(besides: worn) : own
    }
}
