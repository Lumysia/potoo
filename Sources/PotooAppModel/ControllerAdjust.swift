import Foundation

/// How left and right on a controller change a value in place, as on a console's settings: a
/// choice goes to the option beside it and a number by its step. Both stop at the ends and give
/// nil there, and for up and down, so that press moves focus instead.
public enum ControllerAdjust {
    public static func option<Value: Equatable>(after value: Value, in options: [Value], _ direction: GridDirection) -> Value? {
        guard let step = step(direction), !options.isEmpty else { return nil }
        guard let index = options.firstIndex(of: value) else { return step > 0 ? options.first : options.last }
        let next = index + step
        return options.indices.contains(next) ? options[next] : nil
    }

    public static func number<Value: Strideable>(_ value: Value, in range: ClosedRange<Value>, by stride: Value.Stride, _ direction: GridDirection) -> Value? {
        guard let step = step(direction) else { return nil }
        if step > 0 {
            return value < range.upperBound ? min(value.advanced(by: stride), range.upperBound) : nil
        }
        return value > range.lowerBound ? max(value.advanced(by: -stride), range.lowerBound) : nil
    }

    /// The tab or pane `step` places along from `value` among `options`, as a controller's
    /// shoulder buttons go, staying at the first or last at the ends.
    public static func neighbour<Value: Equatable>(of value: Value, in options: [Value], _ step: Int) -> Value {
        guard let index = options.firstIndex(of: value) else { return options.first ?? value }
        return options[min(options.count - 1, max(0, index + step))]
    }

    private static func step(_ direction: GridDirection) -> Int? {
        switch direction {
        case .left: -1
        case .right: 1
        case .up, .down: nil
        }
    }
}
