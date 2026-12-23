import Foundation
import PotooAppModel
import Testing

struct OverlayChordTests {
    private func reads(_ readings: [(Bool, TimeInterval)]) -> [Bool] {
        var reader = OverlayChordReader()
        return readings.map { reader.read(isHeld: $0.0, at: $0.1) }
    }

    @Test func holdingTheChordOpensTheOverlayOnceItHasBeenHeldLongEnough() {
        #expect(reads([(true, 10), (true, 10.3), (true, 10.49), (true, 10.5)]) == [false, false, false, true])
    }

    @Test func aQuickPressNeverOpensIt() {
        #expect(reads([(true, 10), (true, 10.2), (false, 10.3), (true, 10.6), (true, 10.9)]) == [false, false, false, false, false])
    }

    @Test func holdingOnOpensItOnlyOnce() {
        #expect(reads([(true, 10), (true, 10.5), (true, 11), (true, 12)]) == [false, true, false, false])
    }

    @Test func lettingGoAndHoldingAgainOpensItAgain() {
        #expect(reads([(true, 10), (true, 10.5), (false, 10.6), (true, 11), (true, 11.5)]) == [false, true, false, false, true])
    }

    @Test func aControllerWithoutStickClicksUsesMinusAndPlus() {
        #expect(OverlayChord.of(hasStickClicks: true, hasMinus: true) == .stickClicks)
        #expect(OverlayChord.of(hasStickClicks: true, hasMinus: false) == .stickClicks)
        #expect(OverlayChord.of(hasStickClicks: false, hasMinus: true) == .minusAndPlus)
        #expect(OverlayChord.of(hasStickClicks: false, hasMinus: false) == nil)
    }
}
