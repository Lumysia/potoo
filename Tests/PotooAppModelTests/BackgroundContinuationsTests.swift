import PotooInterface
import Testing

@testable import PotooAppModel

final class Continuations {
    private var value = BackgroundContinuations()

    func reconcile(_ tasks: [DownloadsModel.Task], isInFront: Bool) -> [BackgroundContinuations.Command] {
        value.reconcile(tasks, isInFront: isInFront)
    }

    func started(_ title: TitleID) -> Bool { value.started(title) }
    func ended(_ title: TitleID) { value.ended(title) }
}

struct BackgroundContinuationsTests {
    let lantern: TitleID = "0100aaaa00010000"
    let orchard: TitleID = "0100aaaa00020000"

    func task(_ title: TitleID, _ preparation: InstallState.Preparation = .downloading(TransferProgress(downloaded: 1, toDownload: 10))) -> DownloadsModel.Task {
        DownloadsModel.Task(title: title, name: title.rawValue, hostName: nil, preparation: preparation)
    }

    @Test func aGameGetsOneContinuationWhenItsWorkBeginsInFront() {
        let continuations = Continuations()
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [.submit(lantern)])
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [])
        #expect(continuations.started(lantern))
        #expect(continuations.reconcile([task(lantern, .placing)], isInFront: false) == [])
    }

    @Test func workThatBeganBehindTheScreenIsAskedForOnceTheAppComesBack() {
        let continuations = Continuations()
        #expect(continuations.reconcile([task(lantern)], isInFront: false) == [])
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [.submit(lantern)])
    }

    @Test func twoGamesAtOnceHaveOneContinuationEachAndEndSeparately() {
        let continuations = Continuations()
        #expect(continuations.reconcile([task(lantern), task(orchard)], isInFront: true) == [.submit(lantern), .submit(orchard)])
        #expect(continuations.started(lantern) && continuations.started(orchard))
        #expect(continuations.reconcile([task(orchard)], isInFront: true) == [.finish(lantern, succeeded: true)])
        #expect(continuations.reconcile([], isInFront: true) == [.finish(orchard, succeeded: true)])
    }

    @Test func aFailedPreparationEndsItsContinuationAsFailed() {
        let continuations = Continuations()
        _ = continuations.reconcile([task(lantern)], isInFront: true)
        #expect(continuations.started(lantern))
        #expect(continuations.reconcile([task(lantern, .failed(.offline))], isInFront: true) == [.finish(lantern, succeeded: false)])
        #expect(continuations.reconcile([task(lantern, .failed(.offline))], isInFront: true) == [])
    }

    @Test func aContinuationTheSystemEndedIsNotAskedForAgainUntilTheWorkIsOver() {
        let continuations = Continuations()
        _ = continuations.reconcile([task(lantern)], isInFront: true)
        #expect(continuations.started(lantern))
        continuations.ended(lantern)
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [])
        #expect(continuations.reconcile([], isInFront: true) == [])
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [.submit(lantern)])
    }

    @Test func aRefusedRequestIsNotRepeated() {
        let continuations = Continuations()
        _ = continuations.reconcile([task(lantern)], isInFront: true)
        continuations.ended(lantern)
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [])
    }

    @Test func workThatEndedBeforeTheSystemStartedItsContinuationEndsThatAtOnce() {
        let continuations = Continuations()
        _ = continuations.reconcile([task(lantern)], isInFront: true)
        #expect(continuations.reconcile([], isInFront: true) == [.finish(lantern, succeeded: true)])
        #expect(!continuations.started(lantern))
    }
}
