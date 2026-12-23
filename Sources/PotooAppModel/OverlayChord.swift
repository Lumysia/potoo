import Foundation

/// The buttons a player holds together to open the in-game overlay from a controller. Home
/// belongs to the system and + and − to the game, so it is both sticks pressed in, which a game
/// almost never asks for at once, or − and + on a controller whose sticks don't press in.
public enum OverlayChord: Sendable, Equatable {
    case stickClicks
    case minusAndPlus

    /// The chord a controller has: its stick clicks if it has both, else − and + if it has −.
    public static func of(hasStickClicks: Bool, hasMinus: Bool) -> OverlayChord? {
        if hasStickClicks { return .stickClicks }
        return hasMinus ? .minusAndPlus : nil
    }
}

/// Opens the overlay once the chord has been held for `holdTime`, and once only until it is let
/// go, so a quick press of the same buttons reaches the game alone and nothing interrupts it.
public struct OverlayChordReader: Sendable {
    public static let holdTime: TimeInterval = 0.5

    private var heldSince: TimeInterval?
    private var hasOpened = false

    public init() {}

    /// Whether the overlay opens with this reading.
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
