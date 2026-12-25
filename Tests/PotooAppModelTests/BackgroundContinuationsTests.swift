import PotooInterface
import Testing

@testable import PotooAppModel

final class Continuations {
    private var value = BackgroundContinuations()
    private let start = ContinuousClock.now

    func reconcile(_ tasks: [DownloadsModel.Task], isInFront: Bool) -> [BackgroundContinuations.Command] {
        value.reconcile(tasks, isInFront: isInFront)
    }

    func started(_ title: TitleID) -> Bool { value.started(title) }
    func bar(_ task: DownloadsModel.Task, _ phaseDone: Double, after seconds: Int = 0) -> Double {
        value.bar(of: task, phaseDone: phaseDone, at: start + .seconds(seconds))
    }
    func cameBack() { value.cameBack() }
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

    @Test func aContinuationTheSystemEndedIsAskedForAgainOnceThePlayerComesBack() {
        let continuations = Continuations()
        _ = continuations.reconcile([task(lantern)], isInFront: true)
        #expect(continuations.started(lantern))
        continuations.ended(lantern)
        #expect(continuations.reconcile([task(lantern)], isInFront: false) == [])
        continuations.cameBack()
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [.submit(lantern)])
        #expect(continuations.started(lantern))
        #expect(continuations.reconcile([], isInFront: true) == [.finish(lantern, succeeded: true)])
    }

    @Test func comingBackLeavesARunningContinuationAlone() {
        let continuations = Continuations()
        _ = continuations.reconcile([task(lantern)], isInFront: true)
        #expect(continuations.started(lantern))
        continuations.cameBack()
        #expect(continuations.reconcile([task(lantern)], isInFront: true) == [])
    }

    @Test func aRefusedRequestIsNotRepeatedWhileThePlayerStays() {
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

    @Test func aPreparationPickedUpFromAnEarlierRunGetsNoContinuationBeforeItsWorkShows() {
        let continuations = Continuations()
        #expect(continuations.reconcile([task(lantern, .building(nil))], isInFront: true) == [])
        #expect(continuations.reconcile([task(lantern, .failed(.buildFailed))], isInFront: true) == [])
        #expect(continuations.reconcile([task(lantern, .building(.queued(ahead: 0)))], isInFront: true) == [.submit(lantern)])
        #expect(continuations.started(lantern))
        #expect(continuations.reconcile([task(lantern, .building(nil))], isInFront: true) == [])
    }

    @Test func theBarRunsOnceAcrossTheBuildTheDownloadAndTheLayoutAndNeverGoesBack() {
        let continuations = Continuations()
        let building = task(lantern, .building(.queued(ahead: 0)))
        let downloading = task(lantern)
        #expect(continuations.bar(building, 0) == 0)
        let built = continuations.bar(building, 1)
        #expect(built > 0 && built < BackgroundContinuations.fullWhileWorking)
        #expect(continuations.bar(downloading, 0) == built)
        let halfway = continuations.bar(downloading, 0.5)
        #expect(halfway > built)
        #expect(continuations.bar(building, 0.2) >= halfway)
        let downloaded = continuations.bar(downloading, 1)
        #expect(downloaded > halfway && downloaded < BackgroundContinuations.fullWhileWorking)
        #expect(continuations.bar(task(lantern, .placing), 0) >= downloaded)
        #expect(continuations.bar(task(lantern, .placing), 1) == BackgroundContinuations.fullWhileWorking)
        _ = continuations.reconcile([], isInFront: true)
        #expect(continuations.bar(building, 0) == 0)
    }

    @Test func aPlayerLeavesInTheMiddleOfALongStepAndTheBarNeverStandsStill() {
        let continuations = Continuations()
        let building = task(lantern, .building(.queued(ahead: 0)))
        _ = continuations.reconcile([building], isInFront: true)
        #expect(continuations.started(lantern))
        var last = continuations.bar(building, 7.0 / 9)
        for second in stride(from: 10, through: 7200, by: 10) {
            #expect(continuations.reconcile([building], isInFront: false) == [])
            let bar = continuations.bar(building, 7.0 / 9, after: second)
            #expect(bar - last > 1e-6 && bar < 0.4)
            last = bar
        }
        #expect(continuations.bar(task(lantern), 0.5, after: 7201) > 0.4)
        #expect(continuations.reconcile([], isInFront: false) == [.finish(lantern, succeeded: true)])
    }

    @Test func aDownloadThatGoesBackToTheBuildKeepsTheBarMoving() {
        let continuations = Continuations()
        let building = task(lantern, .building(.queued(ahead: 0)))
        let downloading = task(lantern)
        let left = continuations.bar(downloading, 0.8)
        var last = continuations.bar(building, 0, after: 1)
        #expect(last == left)
        for second in stride(from: 11, through: 611, by: 10) {
            let bar = continuations.bar(building, 0, after: second)
            #expect(bar > last)
            last = bar
        }
        let built = continuations.bar(building, 1, after: 612)
        #expect(built > last)
        let halfway = continuations.bar(downloading, 0.5, after: 613)
        #expect(halfway > built && halfway < continuations.bar(downloading, 0.9, after: 614))
        #expect(continuations.bar(task(lantern, .placing), 1, after: 615) == BackgroundContinuations.fullWhileWorking)
    }

    @Test func workThatCountsSetsTheBarByItself() {
        let continuations = Continuations()
        #expect(continuations.bar(task(lantern), 0.1) == continuations.bar(task(lantern), 0.1, after: 9))
        for second in 10...60 {
            let expected = 0.4 + 0.55 * Double(second) / 100
            #expect(abs(continuations.bar(task(lantern), Double(second) / 100, after: second) - expected) < 0.01)
        }
    }
}
