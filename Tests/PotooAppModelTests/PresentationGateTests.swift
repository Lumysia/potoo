import PotooAppModel
import Testing

private struct Presenter {
    var asked: String?
    var gate = PresentationGate()

    var shown: String? { gate.shown(asked) }

    mutating func systemCloses() {
        if gate.takesSystemClose() { asked = nil }
    }

    mutating func leaves(_ page: String) {
        if gate.leaves(page, asked: asked) { asked = nil }
    }
}

struct PresentationGateTests {
    @Test func aTapWhileThePageLeavesOpensItAgainOnceItIsGone() {
        var presenter = Presenter(asked: "downloads")
        presenter.leaves("downloads")
        #expect(presenter.asked == nil)
        presenter.asked = "downloads"
        #expect(presenter.shown == nil)
        presenter.systemCloses()
        #expect(presenter.asked == "downloads")
        presenter.gate.left()
        #expect(presenter.shown == "downloads")
    }

    @Test func aPageThatLeftWithNothingAskedStaysClosed() {
        var presenter = Presenter(asked: "downloads")
        presenter.leaves("downloads")
        presenter.systemCloses()
        presenter.gate.left()
        #expect(presenter.shown == nil)
    }

    @Test func anotherPageAskedForBeforeOneLeavesWaitsAndIsKept() {
        var presenter = Presenter(asked: "downloads")
        presenter.asked = "me"
        presenter.leaves("downloads")
        #expect(presenter.asked == "me")
        #expect(presenter.shown == nil)
        presenter.gate.left()
        #expect(presenter.shown == "me")
    }

    @Test func aPageClosedFromInsideStillCloses() {
        var presenter = Presenter(asked: "me")
        presenter.systemCloses()
        #expect(presenter.asked == nil)
        presenter.leaves("me")
        presenter.gate.left()
        #expect(presenter.shown == nil)
    }

    @Test func aSwitchIsShownAsTheBoolTheSystemTakes() {
        var gate = PresentationGate()
        #expect(gate.shown(true))
        let drops = gate.leaves(true, asked: true)
        #expect(drops)
        #expect(!gate.shown(true))
        gate.left()
        #expect(gate.shown(true))
        #expect(!gate.shown(false))
    }
}
