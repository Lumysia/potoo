import Foundation

public enum OverlayChord: Sendable, Equatable {
    case stickClicks
    case minusAndPlus

    public static func of(hasStickClicks: Bool, hasMinus: Bool) -> OverlayChord? {
        if hasStickClicks { return .stickClicks }
        return hasMinus ? .minusAndPlus : nil
    }
}

public struct OverlayChordReader: Sendable {
    public static let holdTime: TimeInterval = 0.5

    private var heldSince: TimeInterval?
    private var hasOpened = false

    public init() {}

    public mutating func read(isHeld: Bool, at time: TimeInterval) -> Bool {
        guard isHeld else {
            heldSince = nil
            hasOpened = false
            return false
        }
        let since = heldSince ?? time
        heldSince = since
        guard !hasOpened, time - since >= Self.holdTime else { return false }
        hasOpened = true
        return true
    }
}
