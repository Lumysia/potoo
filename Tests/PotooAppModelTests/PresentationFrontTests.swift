import PotooAppModel
import Testing

struct PresentationFrontTests {
    private let downloads = AppPresentation.downloads(.library)

    private func motion(dismissed: Bool = false, interactive: Bool = false, cancelled: Bool = false, presented: Bool = false) -> PageMotion {
        PageMotion(isBeingPresented: presented, isBeingDismissed: dismissed, isInteractive: interactive, isCancelled: cancelled)
    }

    @Test func theSystemsTransitionNamesHowThePageMoves() {
        #expect(motion() == .settled)
        #expect(motion(presented: true) == .arriving)
        #expect(motion(dismissed: true) == .leaving)
        #expect(motion(dismissed: true, interactive: true) == .dragged)
        #expect(motion(dismissed: true, cancelled: true) == .returning)
    }

    @Test func doneClosesThePageAndATapWhileItLeavesOpensItOnceItIsGone() {
        var asked: AppPresentation? = downloads
        #expect(PresentationFront.ownPage(.settled).shows(asked) == downloads)
        asked = nil
        #expect(PresentationFront.ownPage(.settled).shows(asked) == nil)
        asked = downloads
        #expect(PresentationFront.ownPage(motion(dismissed: true)).shows(asked) == nil)
        #expect(PresentationFront.clear.shows(asked) == downloads)
    }

    @Test func swipingDownClosesOnlyOnceTheFingerLetsGo() {
        var asked: AppPresentation? = downloads
        let dragged = PresentationFront.ownPage(motion(dismissed: true, interactive: true))
        #expect(dragged.shows(asked) == downloads)
        let released = PresentationFront.ownPage(motion(dismissed: true))
        if PresentationFront.leavingCloses(downloads, asked: asked) { asked = nil }
        #expect(asked == nil)
        #expect(released.shows(asked) == nil)
        #expect(!released.takesSystemClose)
        #expect(!PresentationFront.clear.takesSystemClose)
    }

    @Test func aTapWhileASwipedPageLeavesOpensItAgainOnceItIsGone() {
        var asked: AppPresentation? = downloads
        if PresentationFront.leavingCloses(downloads, asked: asked) { asked = nil }
        asked = downloads
        #expect(PresentationFront.ownPage(.leaving).shows(asked) == nil)
        #expect(!PresentationFront.ownPage(.leaving).takesSystemClose)
        #expect(PresentationFront.clear.shows(asked) == downloads)
    }

    @Test func aHalfSwipeThatSpringsBackKeepsThePageAndItsButtonsWorking() {
        var asked: AppPresentation? = downloads
        for front in [motion(dismissed: true, interactive: true), motion(dismissed: true, cancelled: true), motion()].map(PresentationFront.ownPage) {
            #expect(front.shows(asked) == downloads)
            #expect(front.takesSystemClose)
        }
        asked = nil
        #expect(PresentationFront.ownPage(.settled).shows(asked) == nil)
        asked = downloads
        #expect(PresentationFront.clear.shows(asked) == downloads)
    }

    @Test func aTapOutsideClosesThePageEvenWhileItIsStillOpening() {
        let opening = PresentationFront.ownPage(motion(presented: true))
        #expect(opening.takesSystemClose)
        var asked: AppPresentation? = downloads
        asked = nil
        #expect(opening.shows(asked) == nil)
        #expect(PresentationFront.ownPage(motion(dismissed: true)).shows(downloads) == nil)
    }

    @Test func aPageThatLeftWithAnotherAskedForKeepsTheOtherRequest() {
        #expect(!PresentationFront.leavingCloses(downloads, asked: AppPresentation.me))
        #expect(!PresentationFront.leavingCloses(downloads, asked: nil))
    }

    @Test func itsOwnButtonOnAnOpenPageNeitherClosesNorFlashesIt() {
        let asked: AppPresentation? = downloads
        for front in [motion(presented: true), motion()].map(PresentationFront.ownPage) {
            #expect(front.shows(asked) == downloads)
        }
    }

    @Test func anotherButtonClosesThePageThenOpensItsOwnOnceTheFirstIsGone() {
        let me: AppPresentation? = .me
        #expect(PresentationFront.otherPage.shows(me) == nil)
        #expect(!PresentationFront.otherPage.shows(true))
        #expect(PresentationFront.clear.shows(me) == .me)
        #expect(PresentationFront.clear.shows(true))
    }

    @Test func onlyAPageStillOnScreenHoldsARequestBack() {
        let fronts = [PresentationFront.clear, .otherPage] + PageMotion.allCases.map(PresentationFront.ownPage)
        let held = fronts.filter { $0.shows(downloads) == nil }
        #expect(held == [.otherPage, .ownPage(.leaving)])
        #expect(fronts.filter { !$0.shows(true) } == held)
        #expect(fronts.allSatisfy { $0.shows(nil as AppPresentation?) == nil && !$0.shows(false) })
        #expect(fronts.filter(\.takesSystemClose) == [.ownPage(.arriving), .ownPage(.settled), .ownPage(.dragged), .ownPage(.returning)])
    }
}
