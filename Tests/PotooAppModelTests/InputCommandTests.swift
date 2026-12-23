import Foundation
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

    @Test func theTopLayerIsTheOneThatAnswers() {
        var targets = CommandTargets<String>()
        #expect(targets.topLayer() == nil)
        targets.add("home", layer: 0)
        targets.add("sheet", layer: 1)
        #expect(targets.topLayer() == 1)
        #expect(targets.topLayer(from: InputLayer.overlay) == nil)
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

    @Test func aSheetsOwnButtonsAnswerBeforeClosingIt() {
        var targets = CommandTargets<String>()
        targets.add("close", layer: 1, isFallback: true)
        targets.add("confirm", layer: 1, isFallback: true)
        targets.add("discard question", layer: 1)
        targets.add("list", layer: 1)
        #expect(targets.answering() == ["list", "discard question", "confirm", "close"])
    }

    @Test func aFallbackStillOnlyAnswersInTheTopLayer() {
        var targets = CommandTargets<String>()
        targets.add("home", layer: 0)
        targets.add("close", layer: 1, isFallback: true)
        #expect(targets.answering() == ["close"])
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

    @Test func everyQuickPressMovesTheLeadOnAndTheLastOnesStopAtItsEnd() {
        let row = (1...8).map { TitleID("game \($0)") }
        var chosen: TitleID? = row[0]
        var reached: [TitleID?] = []
        for _ in 0..<5 {
            chosen = HomeFocus.lead.moved(.right, chosen: chosen, lead: row, shelf: shelf).chosen
            reached.append(chosen)
        }
        #expect(reached == Array(row[1...5]))
        for _ in 0..<5 {
            chosen = HomeFocus.lead.moved(.right, chosen: chosen, lead: row, shelf: shelf).chosen
        }
        #expect(chosen == row[7])
        for _ in 0..<12 {
            chosen = HomeFocus.lead.moved(.left, chosen: chosen, lead: row, shelf: shelf).chosen
        }
        #expect(chosen == row[0])
    }
}

struct CarouselSwipeTests {
    let pitch = 100.0

    @Test func aShortSlowDragGoesBack() {
        #expect(CarouselSwipe.landing(from: 2, translation: -30, predicted: -40, pitch: pitch, count: 5) == 2)
    }

    @Test func aFlickMovesOnByOne() {
        #expect(CarouselSwipe.landing(from: 2, translation: -20, predicted: -90, pitch: pitch, count: 5) == 3)
        #expect(CarouselSwipe.landing(from: 2, translation: 20, predicted: 400, pitch: pitch, count: 5) == 1)
    }

    @Test func aLongDragLandsWhereItWentAndNotFarBeyond() {
        #expect(CarouselSwipe.landing(from: 0, translation: -210, predicted: -230, pitch: pitch, count: 8) == 2)
        #expect(CarouselSwipe.landing(from: 0, translation: -210, predicted: -900, pitch: pitch, count: 8) == 3)
    }

    @Test func aSwipeStopsAtTheEnds() {
        #expect(CarouselSwipe.landing(from: 4, translation: -80, predicted: -300, pitch: pitch, count: 5) == 4)
        #expect(CarouselSwipe.landing(from: 0, translation: 80, predicted: 300, pitch: pitch, count: 5) == 0)
    }

    @Test func theRowFollowsADragFullyInsideAndPartlyPastAnEnd() {
        #expect(followed(-150, from: 1).isAbout(-150))
        #expect(followed(50, from: 0).isAbout(15))
        #expect(followed(-150, from: 4).isAbout(-45))
        #expect(followed(150, from: 1).isAbout(115))
    }

    private func followed(_ translation: Double, from index: Int) -> Double {
        CarouselSwipe.followed(translation, from: index, pitch: pitch, count: 5)
    }
}

private extension Double {
    func isAbout(_ other: Double) -> Bool { abs(self - other) < 0.001 }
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

struct QuestionPresentationTests {
    @Test func aQuestionAskedWithThePointerIsTheSystemsDialog() {
        var style = QuestionPresentation<String>()
        style.update(question: "quit", controllerInUse: false)
        #expect(!style.usesPanel(for: "quit", controllerInUse: false))
    }

    @Test func aClickLeavesAQuestionInThePanelItWasAskedIn() {
        var style = QuestionPresentation<String>()
        style.update(question: "quit", controllerInUse: true)
        #expect(style.usesPanel(for: "quit", controllerInUse: true))
        #expect(style.usesPanel(for: "quit", controllerInUse: false))
        style.update(question: "quit", controllerInUse: false)
        #expect(style.usesPanel(for: "quit", controllerInUse: false))
    }

    @Test func theControllerMovesADialogsQuestionToThePanel() {
        var style = QuestionPresentation<String>()
        style.update(question: "quit", controllerInUse: false)
        #expect(style.usesPanel(for: "quit", controllerInUse: true))
        style.update(question: "quit", controllerInUse: true)
        #expect(style.usesPanel(for: "quit", controllerInUse: false))
    }

    @Test func theNextQuestionStartsWhereThePlayerIs() {
        var style = QuestionPresentation<String>()
        style.update(question: "quit", controllerInUse: true)
        style.update(question: nil, controllerInUse: false)
        #expect(!style.usesPanel(for: "quit", controllerInUse: false))
        style.update(question: "quit", controllerInUse: true)
        #expect(!style.usesPanel(for: "remove", controllerInUse: false))
        #expect(!style.usesPanel(for: nil, controllerInUse: true))
    }
}

struct FocusLayoutTests {
    private func playPanel() -> FocusLayout<String> {
        var layout = FocusLayout<String>()
        layout.add("cancel", isInBar: true)
        layout.setFrame("cancel", CGRect(x: 300, y: 200, width: 80, height: 30))
        layout.add("together", isDefault: true)
        layout.setFrame("together", CGRect(x: 20, y: 60, width: 180, height: 40))
        layout.add("offline")
        layout.setFrame("offline", CGRect(x: 210, y: 60, width: 180, height: 40))
        return layout
    }

    @Test func downFromTheLastRowReachesTheSheetsCancel() {
        var layout = playPanel()
        #expect(layout.focused == "together")
        _ = layout.move(.down)
        #expect(layout.focused == "cancel")
        _ = layout.move(.up)
        #expect(layout.focused == "offline")
    }

    @Test func focusNeverStartsInABarAboveTheRows() {
        var layout = FocusLayout<String>()
        layout.add("cancel", isInBar: true)
        layout.setFrame("cancel", CGRect(x: 10, y: 5, width: 60, height: 30))
        layout.add("first")
        layout.setFrame("first", CGRect(x: 10, y: 80, width: 300, height: 44))
        #expect(layout.focused == "first")
        _ = layout.move(.up)
        #expect(layout.focused == "cancel")
    }

    @Test func aBarAloneStillTakesFocus() {
        var layout = FocusLayout<String>()
        layout.add("done", isInBar: true)
        #expect(layout.focused == "done")
    }

    private func toolbar() -> FocusLayout<String> {
        var layout = FocusLayout<String>(waitsToBeEntered: true)
        layout.add("downloads", isInBar: true)
        layout.setFrame("downloads", CGRect(x: 448, y: 8, width: 80, height: 36))
        layout.add("me", isInBar: true)
        layout.setFrame("me", CGRect(x: 536, y: 8, width: 36, height: 36))
        return layout
    }

    @Test func aToolbarHoldsNoFocusUntilItIsEntered() {
        var layout = toolbar()
        #expect(layout.focused == nil)
        let movedBeforeEntering = layout.move(.right)
        #expect(!movedBeforeEntering)
        let entered = layout.enter()
        #expect(entered)
        #expect(layout.focused == "downloads")
        _ = layout.move(.right)
        #expect(layout.focused == "me")
        layout.leave()
        #expect(layout.focused == nil)
        _ = layout.enter()
        #expect(layout.focused == "downloads")
    }

    @Test func aToolbarLeftWithoutItemsWaitsAgain() {
        var layout = toolbar()
        _ = layout.enter()
        layout.remove("downloads")
        #expect(layout.focused == "me")
        layout.remove("me")
        #expect(layout.focused == nil)
        layout.add("me", isInBar: true)
        #expect(layout.focused == nil)
        var empty = FocusLayout<String>(waitsToBeEntered: true)
        let enteredEmpty = empty.enter()
        #expect(!enteredEmpty)
    }

    @Test func aPaneShownAloneTakesFocusAndWaitsAgainBesideItsList() {
        var layout = FocusLayout<String>(waitsToBeEntered: true)
        layout.add("decline")
        layout.setFrame("decline", CGRect(x: 0, y: 0, width: 80, height: 30))
        layout.add("accept")
        layout.setFrame("accept", CGRect(x: 100, y: 0, width: 80, height: 30))
        #expect(layout.focused == nil)
        layout.waitsToBeEntered = false
        #expect(layout.focused == "decline")
        layout.leave()
        #expect(layout.focused == "decline")
        layout.waitsToBeEntered = true
        #expect(layout.focused == nil)
    }

    @Test func everyDirectionHasItsOpposite() {
        for direction in GridDirection.allCases {
            #expect(direction.opposite != direction)
            #expect(direction.opposite.opposite == direction)
        }
    }
}

struct ControllerAdjustTests {
    @Test func leftAndRightGoToTheOptionBesideAndStopAtTheEnds() {
        let options = ["low", "medium", "high"]
        #expect(ControllerAdjust.option(after: "medium", in: options, .right) == "high")
        #expect(ControllerAdjust.option(after: "medium", in: options, .left) == "low")
        #expect(ControllerAdjust.option(after: "high", in: options, .right) == nil)
        #expect(ControllerAdjust.option(after: "low", in: options, .left) == nil)
    }

    @Test func upAndDownNeverChangeAValue() {
        #expect(ControllerAdjust.option(after: "low", in: ["low", "high"], .down) == nil)
        #expect(ControllerAdjust.number(4, in: 1...8, by: 1, .up) == nil)
    }

    @Test func aValueOutsideTheOptionsStartsFromTheEndItIsPushedFrom() {
        #expect(ControllerAdjust.option(after: "other", in: ["low", "high"], .right) == "low")
        #expect(ControllerAdjust.option(after: "other", in: ["low", "high"], .left) == "high")
    }

    @Test func aNumberMovesByItsStepAndLandsOnItsLimits() {
        #expect(ControllerAdjust.number(4, in: 2...8, by: 3, .right) == 7)
        #expect(ControllerAdjust.number(7, in: 2...8, by: 3, .right) == 8)
        #expect(ControllerAdjust.number(8, in: 2...8, by: 3, .right) == nil)
        #expect(ControllerAdjust.number(3.0, in: 2.0...8.0, by: 1.5, .left) == 2.0)
        #expect(ControllerAdjust.number(2.0, in: 2.0...8.0, by: 1.5, .left) == nil)
    }

    @Test func shoulderButtonsGoToTheNeighbourAndStayAtTheEnds() {
        let panes = ["games", "storage", "network"]
        #expect(ControllerAdjust.neighbour(of: "storage", in: panes, 1) == "network")
        #expect(ControllerAdjust.neighbour(of: "network", in: panes, 1) == "network")
        #expect(ControllerAdjust.neighbour(of: "games", in: panes, -1) == "games")
        #expect(ControllerAdjust.neighbour(of: "gone", in: panes, 1) == "games")
    }
}
