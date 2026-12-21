import PotooAppModel
import PotooInterface
import Testing

struct CommandTargetsTests {
    @Test func theLatestOfTheTopLayerAsksFirst() {
        var targets = CommandTargets<String>()
        targets.add("home", layer: 0)
        targets.add("tabs", layer: 0)
        #expect(targets.answering() == ["tabs", "home"])
    }

    @Test func aSheetSilencesWhatIsBehindItUntilItGoes() {
        var targets = CommandTargets<String>()
        targets.add("home", layer: 0)
        targets.add("sheet", layer: 1)
        targets.add("sheet list", layer: 1)
        #expect(targets.answering() == ["sheet list", "sheet"])
        targets.remove("sheet list")
        targets.remove("sheet")
        #expect(targets.answering() == ["home"])
    }

    @Test func addingAgainMovesATargetToTheFront() {
        var targets = CommandTargets<String>()
        targets.add("home", layer: 0)
        targets.add("tabs", layer: 0)
        targets.add("home", layer: 0)
        #expect(targets.answering() == ["home", "tabs"])
    }

    @Test func whileAGameIsInFrontOnlyItsMenuAnswers() {
        var targets = CommandTargets<String>()
        targets.add("home", layer: InputLayer.window)
        #expect(targets.answering(from: InputLayer.overlay).isEmpty)
        targets.add("menu", layer: InputLayer.overlay)
        #expect(targets.answering(from: InputLayer.overlay) == ["menu"])
    }
}

struct SectionNeighbourTests {
    @Test func shouldersStepThroughTheTabsAndStopAtTheEnds() {
        #expect(AppSection.home.neighbour(1) == .friends)
        #expect(AppSection.friends.neighbour(-1) == .home)
        #expect(AppSection.home.neighbour(-1) == .home)
        #expect(AppSection.library.neighbour(1) == .library)
    }
}

struct GamepadReaderTests {
    @Test func aButtonGivesItsCommandOnceWhenItGoesDown() {
        var reader = GamepadReader()
        #expect(reader.read(GamepadState(pressed: [.a]), at: 0) == [.activate])
        #expect(reader.read(GamepadState(pressed: [.a]), at: 0.5).isEmpty)
        #expect(reader.read(.neutral, at: 0.6).isEmpty)
        #expect(reader.read(GamepadState(pressed: [.a, .rightShoulder]), at: 0.7) == [.activate, .nextSection])
    }

    @Test func aHeldDirectionMovesThenRepeatsAfterADelay() {
        var reader = GamepadReader()
        let right = GamepadState(dpadX: 1)
        #expect(reader.read(right, at: 0) == [.move(.right)])
        #expect(reader.read(right, at: 0.2).isEmpty)
        #expect(reader.read(right, at: 0.41) == [.move(.right)])
        #expect(reader.read(right, at: 0.45).isEmpty)
        #expect(reader.read(right, at: 0.53) == [.move(.right)])
        #expect(reader.read(.neutral, at: 0.6).isEmpty)
        #expect(reader.read(right, at: 0.61) == [.move(.right)])
    }

    @Test func theStickStartsPastHalfwayAndLetsGoBelowAThird() {
        var reader = GamepadReader()
        #expect(reader.read(GamepadState(stickX: -0.45), at: 0).isEmpty)
        #expect(reader.read(GamepadState(stickX: -0.6), at: 0.1) == [.move(.left)])
        #expect(reader.read(GamepadState(stickX: -0.35), at: 0.2).isEmpty)
        #expect(reader.read(GamepadState(stickX: -0.2), at: 0.3).isEmpty)
        #expect(reader.read(GamepadState(stickX: -0.45), at: 0.4).isEmpty)
    }

    @Test func theStickTakesTheAxisItIsPushedFurthestAlong() {
        var reader = GamepadReader()
        #expect(reader.read(GamepadState(stickX: 0.5, stickY: -0.8), at: 0) == [.move(.down)])
    }

    @Test func turningToAnotherDirectionMovesAtOnce() {
        var reader = GamepadReader()
        #expect(reader.read(GamepadState(dpadX: -1), at: 0) == [.move(.left)])
        #expect(reader.read(GamepadState(dpadY: 1), at: 0.05) == [.move(.up)])
    }
}

struct HomeFocusTests {
    let lead = ["a", "b", "c"].map { TitleID($0) }
    let shelf = ["x", "y"].map { TitleID($0) }

    @Test func leftAndRightGoThroughTheLeadAndStopAtItsEnds() {
        let first = HomeFocus.lead.moved(.left, chosen: lead[0], lead: lead, shelf: shelf)
        #expect(first.focus == .lead)
        #expect(first.chosen == lead[0])
        #expect(HomeFocus.lead.moved(.right, chosen: lead[0], lead: lead, shelf: shelf).chosen == lead[1])
        #expect(HomeFocus.lead.moved(.right, chosen: lead[2], lead: lead, shelf: shelf).chosen == lead[2])
        #expect(HomeFocus.lead.moved(.left, chosen: lead[2], lead: lead, shelf: shelf).chosen == lead[1])
    }

    @Test func aLeadWithNoChoiceYetStartsAtItsFirstGame() {
        #expect(HomeFocus.lead.moved(.right, chosen: nil, lead: lead, shelf: shelf).chosen == lead[0])
    }

    @Test func downGoesFromTheLeadToItsSettingsAndOnToTheShelf() {
        #expect(HomeFocus.lead.moved(.down, chosen: lead[1], lead: lead, shelf: shelf) == (.settings, lead[1]))
        #expect(HomeFocus.settings.moved(.down, chosen: lead[1], lead: lead, shelf: shelf).focus == .shelf(shelf[0]))
        #expect(HomeFocus.settings.moved(.down, chosen: lead[1], lead: lead, shelf: []).focus == .settings)
    }

    @Test func upAndLeftGoBack() {
        #expect(HomeFocus.settings.moved(.up, chosen: lead[0], lead: lead, shelf: shelf).focus == .lead)
        #expect(HomeFocus.settings.moved(.left, chosen: lead[0], lead: lead, shelf: shelf).focus == .lead)
        #expect(HomeFocus.shelf(shelf[1]).moved(.up, chosen: lead[0], lead: lead, shelf: shelf).focus == .settings)
        #expect(HomeFocus.lead.moved(.up, chosen: lead[0], lead: lead, shelf: shelf).focus == .lead)
    }

    @Test func theShelfMovesAlongItselfAndStopsAtItsEnds() {
        #expect(HomeFocus.shelf(shelf[0]).moved(.right, chosen: lead[0], lead: lead, shelf: shelf).focus == .shelf(shelf[1]))
        #expect(HomeFocus.shelf(shelf[1]).moved(.right, chosen: lead[0], lead: lead, shelf: shelf).focus == .shelf(shelf[1]))
        #expect(HomeFocus.shelf(shelf[0]).moved(.left, chosen: lead[0], lead: lead, shelf: shelf).focus == .shelf(shelf[0]))
    }

    @Test func movingOnTheShelfLeavesTheLeadsGameAlone() {
        #expect(HomeFocus.shelf(shelf[0]).moved(.right, chosen: lead[2], lead: lead, shelf: shelf).chosen == lead[2])
    }

    @Test func focusFollowsHomeWhenItsRowsChange() {
        #expect(HomeFocus.shelf(TitleID("gone")).placed(lead: lead, shelf: shelf) == .shelf(shelf[0]))
        #expect(HomeFocus.shelf(TitleID("gone")).placed(lead: lead, shelf: []) == .lead)
        #expect(HomeFocus.settings.placed(lead: [], shelf: shelf) == .shelf(shelf[0]))
        #expect(HomeFocus.settings.placed(lead: lead, shelf: []) == .settings)
    }
}

@Suite struct SectionedGridTests {
    let sections = [["a", "b", "c", "d", "e"], [], ["x", "y"], ["p"]]

    private func move(_ id: String?, _ direction: GridDirection, columns: Int = 3) -> String? {
        GridSelection.moved(from: id, direction, columns: columns, sections: sections)
    }

    @Test func startsAtTheFirstItem() {
        #expect(move(nil, .down) == "a")
        #expect(move("gone", .right) == "a")
        #expect(GridSelection.moved(from: "a", .down, columns: 3, sections: [[String]]()) == nil)
    }

    @Test func movesInsideASectionFirst() {
        #expect(move("a", .down) == "d")
        #expect(move("b", .down) == "e")
        #expect(move("e", .up) == "b")
        #expect(move("c", .right) == "d")
    }

    @Test func leftAndRightStopAtASectionsEnds() {
        #expect(move("e", .right) == "e")
        #expect(move("x", .left) == "x")
    }

    @Test func downFromTheLastRowGoesToTheSameColumnBelowSkippingEmptySections() {
        #expect(move("d", .down) == "x")
        #expect(move("e", .down) == "y")
        #expect(move("y", .down) == "p")
        #expect(move("p", .down) == "p")
    }

    @Test func upFromTheFirstRowGoesToTheLastRowAbove() {
        #expect(move("x", .up) == "d")
        #expect(move("y", .up) == "e")
        #expect(move("p", .up) == "x")
        #expect(move("a", .up) == "a")
    }

    @Test func aListIsOneColumn() {
        #expect(move("e", .down, columns: 1) == "x")
        #expect(move("x", .up, columns: 1) == "e")
        #expect(move("x", .down, columns: 1) == "y")
    }
}
