import Foundation

public enum GamepadButton: Hashable, Sendable, CaseIterable {
    case a, b, menu, leftShoulder, rightShoulder

    public var command: InputCommand {
        switch self {
        case .a: .activate
        case .b: .back
        case .menu: .menu
        case .leftShoulder: .previousSection
        case .rightShoulder: .nextSection
        }
    }
}

public struct GamepadState: Equatable, Sendable {
    public var dpadX: Float
    public var dpadY: Float
    public var stickX: Float
    public var stickY: Float
    public var pressed: Set<GamepadButton>

    public init(dpadX: Float = 0, dpadY: Float = 0, stickX: Float = 0, stickY: Float = 0, pressed: Set<GamepadButton> = []) {
        self.dpadX = dpadX
        self.dpadY = dpadY
        self.stickX = stickX
        self.stickY = stickY
        self.pressed = pressed
    }

    public static let neutral = GamepadState()
}

/// The stick starts past `pressThreshold` and stops under `releaseThreshold`, so one resting near
/// the edge doesn't flicker.
public struct GamepadReader: Sendable {
    public static let pressThreshold: Float = 0.5
    public static let releaseThreshold: Float = 0.3
    public static let repeatDelay: TimeInterval = 0.4
    public static let repeatInterval: TimeInterval = 0.11

    private var direction: GridDirection?
    private var nextRepeat: TimeInterval = 0
    private var pressed: Set<GamepadButton> = []

    public init() {}

    public mutating func read(_ state: GamepadState, at time: TimeInterval) -> [InputCommand] {
        var commands = GamepadButton.allCases.filter { state.pressed.contains($0) && !pressed.contains($0) }.map(\.command)
        pressed = state.pressed
        let held = Self.direction(of: state, holding: direction)
        if held != direction {
            direction = held
            if let held {
                commands.append(.move(held))
                nextRepeat = time + Self.repeatDelay
            }
        } else if let held, time >= nextRepeat {
            commands.append(.move(held))
            nextRepeat = time + Self.repeatInterval
        }
        return commands
    }

    static func direction(of state: GamepadState, holding: GridDirection?) -> GridDirection? {
        let pointers = [(state.dpadX, state.dpadY), (state.stickX, state.stickY)]
        if let holding, pointers.contains(where: { push($0, toward: holding) >= releaseThreshold }) {
            return holding
        }
        guard let (x, y) = pointers.first(where: { max(abs($0.0), abs($0.1)) >= pressThreshold }) else { return nil }
        return abs(x) >= abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .up : .down)
    }

    private static func push(_ pointer: (Float, Float), toward direction: GridDirection) -> Float {
        switch direction {
        case .left: -pointer.0
        case .right: pointer.0
        case .up: pointer.1
        case .down: -pointer.1
        }
    }
}
