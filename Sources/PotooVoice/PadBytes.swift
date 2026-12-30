import Foundation
import PotooInterface

/// How a controller's state travels: the buttons and four stick axes, two bytes each, the higher first.
enum PadBytes {
    static func pack(_ pad: PadState) -> Data {
        let words = [pad.buttons.rawValue] + [pad.leftStick.x, pad.leftStick.y, pad.rightStick.x, pad.rightStick.y].map(UInt16.init(bitPattern:))
        return Data(words.flatMap { [UInt8($0 >> 8), UInt8(truncatingIfNeeded: $0)] })
    }

    static func unpack(_ bytes: Data) -> PadState? {
        let bytes = Array(bytes)
        guard bytes.count == 10 else { return nil }
        let words = stride(from: 0, to: 10, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        let axes = words.map(Int16.init(bitPattern:))
        return PadState(buttons: .init(rawValue: words[0]), leftStick: .init(x: axes[1], y: axes[2]), rightStick: .init(x: axes[3], y: axes[4]))
    }
}
