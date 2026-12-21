import XCTest

final class SystemBarTaps: XCTestCase {
    @MainActor func testTabsAndMeAnswerTaps() {
        let app = XCUIApplication()
        app.launch()
        let me = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Me:")).firstMatch
        XCTAssertTrue(me.waitForExistence(timeout: 30))
        for tab in ["Friends", "Activity", "Library", "Home"] {
            let button = app.buttons[tab].firstMatch
            button.tap()
            let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: button)
            wait(for: [selected], timeout: 5)
        }
        me.tap()
        XCTAssertTrue(app.navigationBars["Me"].waitForExistence(timeout: 5))
    }
}
