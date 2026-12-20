/// The colour of the ring around a device's picture, on the devices list, in rooms and in games.
/// Every device of a person has its own, picked from the colours players pick from.
public enum DeviceRing {
    public static let colors = PlayerAvatar.colors

    /// The first colour that fewest of `taken` use, so a person's devices don't share one while
    /// an unused colour is left.
    public static func unused(besides taken: [String]) -> String {
        let counts = Dictionary(taken.map { ($0, 1) }, uniquingKeysWith: +)
        return colors.min { counts[$0, default: 0] < counts[$1, default: 0] } ?? colors[0]
    }
}
