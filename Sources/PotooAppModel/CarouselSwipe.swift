import Foundation

public enum CarouselSwipe {
    static let resistance = 0.3

    public static func landing(from index: Int, translation: Double, predicted: Double, pitch: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        guard pitch > 0 else { return clamped(index, count: count) }
        let reached = (-translation / pitch).rounded()
        let carried = (-predicted / pitch).rounded()
        let steps = min(reached + 1, max(reached - 1, carried))
        return clamped(index + Int(steps), count: count)
    }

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
