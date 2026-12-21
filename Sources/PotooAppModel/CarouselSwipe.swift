import Foundation

/// How a row of equally spaced items, one of them chosen and in the middle, follows a swipe. The
/// chosen index is the only thing that places the row: a swipe moves it with the finger while it
/// lasts and then picks an index, so a swipe, the keys and a controller never pull it two ways.
public enum CarouselSwipe {
    /// How much of a drag past the first or the last item the row still follows.
    static let resistance = 0.3

    /// The index a swipe lands on: the one nearest where its speed would carry the row, at most
    /// one past the item it was dragged to, so a flick moves on by one and a long drag as far
    /// as it went. `translation` and `predicted` are positive towards the start of the row.
    public static func landing(from index: Int, translation: Double, predicted: Double, pitch: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        guard pitch > 0 else { return clamped(index, count: count) }
        let reached = (-translation / pitch).rounded()
        let carried = (-predicted / pitch).rounded()
        let steps = min(reached + 1, max(reached - 1, carried))
        return clamped(index + Int(steps), count: count)
    }

    /// How far the row moves for a drag of `translation`: all of it between the ends, and only a
    /// part of what goes past the first or the last item.
    public static func followed(_ translation: Double, from index: Int, pitch: Double, count: Int) -> Double {
        guard pitch > 0, count > 0 else { return 0 }
        let position = Double(index) - translation / pitch
        let inside = min(Double(count - 1), max(0, position))
        return ((Double(index) - inside) + (inside - position) * resistance) * pitch
    }

    private static func clamped(_ index: Int, count: Int) -> Int {
        min(count - 1, max(0, index))
    }
}
