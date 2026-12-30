import Testing
@testable import PotooInProcess

@Suite struct GameFocusTests {
    @Test func anOverlayThatSuspendsTakesTheGameToTheBackgroundAndBack() {
        var focus = GameFocus()
        #expect(focus.suspend(true) == [0, 1])
        #expect(focus.suspend(false) == [2, 3])
        #expect(focus.level == .active)
    }

    @Test func anEndingGameIsNotWokenByTheClosingOverlayOrTheScene() {
        var focus = GameFocus()
        _ = focus.suspend(true)
        focus.end()
        #expect(focus.suspend(false).isEmpty)
        for event: GameFocus.Event in [0, 1, 2, 3] {
            #expect(focus.scene(event).isEmpty)
        }
    }

    @Test func anOverlayOverARoomGameLeavesItsFocusAlone() {
        var focus = GameFocus()
        #expect(focus.suspend(false).isEmpty)
    }

    @Test func leavingTheAppUnderASuspendingOverlayChangesNothingUntilItCloses() {
        var focus = GameFocus()
        _ = focus.suspend(true)
        for event: GameFocus.Event in [0, 1, 2, 3] {
            #expect(focus.scene(event).isEmpty)
        }
        #expect(focus.suspend(false) == [2, 3])
    }

    @Test func closingTheOverlayWhileTheAppIsAwayKeepsTheGameThere() {
        var focus = GameFocus()
        _ = focus.suspend(true)
        _ = focus.scene(0)
        _ = focus.scene(1)
        #expect(focus.suspend(false).isEmpty)
        #expect(focus.scene(2) == [2])
        #expect(focus.scene(3) == [3])
    }

    @Test func theScenesOwnLifecyclePassesThrough() {
        var focus = GameFocus()
        #expect([0, 1, 2, 3].flatMap { focus.scene($0) } == [0, 1, 2, 3])
    }
}
