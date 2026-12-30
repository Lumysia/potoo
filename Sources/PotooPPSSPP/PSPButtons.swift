/// The console's buttons, numbered as it does.
struct PSPButtons: OptionSet, Sendable {
    let rawValue: UInt32

    static let select = PSPButtons(rawValue: 0x0001)
    static let start = PSPButtons(rawValue: 0x0008)
    static let up = PSPButtons(rawValue: 0x0010)
    static let right = PSPButtons(rawValue: 0x0020)
    static let down = PSPButtons(rawValue: 0x0040)
    static let left = PSPButtons(rawValue: 0x0080)
    static let leftShoulder = PSPButtons(rawValue: 0x0100)
    static let rightShoulder = PSPButtons(rawValue: 0x0200)
    static let triangle = PSPButtons(rawValue: 0x1000)
    static let circle = PSPButtons(rawValue: 0x2000)
    static let cross = PSPButtons(rawValue: 0x4000)
    static let square = PSPButtons(rawValue: 0x8000)
}
