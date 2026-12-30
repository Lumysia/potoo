/// What a controller holds at one moment, by where its buttons are and not by what is printed on them.
public struct PadState: Hashable, Sendable {
    public struct Buttons: OptionSet, Hashable, Sendable {
        public let rawValue: UInt16

        public init(rawValue: UInt16) { self.rawValue = rawValue }

        public static let right = Buttons(rawValue: 1 << 0)
        public static let bottom = Buttons(rawValue: 1 << 1)
        public static let top = Buttons(rawValue: 1 << 2)
        public static let left = Buttons(rawValue: 1 << 3)
        public static let leftStick = Buttons(rawValue: 1 << 4)
        public static let rightStick = Buttons(rawValue: 1 << 5)
        public static let leftShoulder = Buttons(rawValue: 1 << 6)
        public static let rightShoulder = Buttons(rawValue: 1 << 7)
        public static let leftTrigger = Buttons(rawValue: 1 << 8)
        public static let rightTrigger = Buttons(rawValue: 1 << 9)
        public static let menu = Buttons(rawValue: 1 << 10)
        public static let options = Buttons(rawValue: 1 << 11)
        public static let dpadLeft = Buttons(rawValue: 1 << 12)
        public static let dpadUp = Buttons(rawValue: 1 << 13)
        public static let dpadRight = Buttons(rawValue: 1 << 14)
        public static let dpadDown = Buttons(rawValue: 1 << 15)
    }

    /// Each way from `-most` to `most`, right and up being positive.
    public struct Stick: Hashable, Sendable {
        public static let most: Int16 = .max

        public var x: Int16
        public var y: Int16

        public init(x: Int16 = 0, y: Int16 = 0) {
            self.x = max(-Self.most, x)
            self.y = max(-Self.most, y)
        }

        public init(_ x: Float, _ y: Float) {
            func whole(_ part: Float) -> Int16 { Int16(max(-1, min(1, part)) * Float(Self.most)) }
            self.init(x: whole(x), y: whole(y))
        }
    }

    public var buttons: Buttons
    public var leftStick: Stick
    public var rightStick: Stick

    /// Nothing held.
    public init(buttons: Buttons = [], leftStick: Stick = Stick(), rightStick: Stick = Stick()) {
        self.buttons = buttons
        self.leftStick = leftStick
        self.rightStick = rightStick
    }
}
