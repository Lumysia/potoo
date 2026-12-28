import Foundation
import PotooInterface
import Testing
@testable import PotooAppModel

@Suite struct CombinedProgressTests {
    private let start = ContinuousClock.now
    private let a: TitleID = "a", b: TitleID = "b", c: TitleID = "c"

    private func queued(_ title: TitleID, _ seconds: Int?, ahead: Int = 1) -> DownloadsModel.Task {
        task(title, .building(.queued(ahead: ahead, remaining: seconds.map { .seconds($0) })))
    }

    private func running(_ title: TitleID, _ left: Int?, overall: Double = 0) -> DownloadsModel.Task {
        task(title, .building(.running(BuildProgress(job: "job", requests: [], step: BuildStep(name: "code", reused: false), stepIndex: 0, stepCount: 1, elapsed: .zero, overall: overall, remaining: left.map { .seconds($0) }))))
    }

    private func task(_ title: TitleID, _ preparation: InstallState.Preparation, download: Int64? = nil) -> DownloadsModel.Task {
        DownloadsModel.Task(title: title, name: title.rawValue, hostName: nil, preparation: preparation, expectedDownload: download)
    }

    @Test func threeBuildsInARowFillTheRingOnce() throws {
        var progress = CombinedProgress()
        let titles = [a, b, c]
        var last = 0.0, second = 0
        for (place, title) in titles.enumerated() {
            for left in stride(from: 95, through: 1, by: -2) {
                let tasks = [running(title, left, overall: Double(95 - left) / 95)] + titles[(place + 1)...].map { queued($0, 95) }
                progress.follow(tasks, finished: place > 0 ? [titles[place - 1]] : [], at: start + .seconds(second))
                second += 2
                let now = try #require(progress.fraction)
                #expect(now >= last && now < 1)
                last = now
            }
            #expect(abs(last - Double(place + 1) / 3) < 0.06, "after \(place + 1)")
        }
        progress.follow([], finished: [c], at: start + .seconds(second))
        #expect(progress.fraction == nil)
    }

    @Test func aGameThatJoinsOrAWorseEstimateNeverMovesItBack() throws {
        var progress = CombinedProgress()
        progress.follow([running(a, 95)], at: start)
        for second in stride(from: 2, through: 50, by: 2) { progress.follow([running(a, 95 - second)], at: start + .seconds(second)) }
        let half = try #require(progress.fraction)
        #expect(abs(half - 0.5) < 0.01)
        progress.follow([running(a, 45), queued(b, 1000)], at: start + .seconds(50))
        #expect(progress.fraction == half)
        progress.follow([running(a, 400), queued(b, 1000)], at: start + .seconds(52))
        let later = try #require(progress.fraction)
        #expect(later >= half && later < half + 0.01)
    }

    @Test func aFinishedGameCountsAsDoneAndAStoppedOrFailedOneDoesNot() throws {
        var finished = CombinedProgress()
        finished.follow([queued(a, 95), queued(b, 95)], at: start)
        #expect(finished.fraction == 0)
        var stopped = finished, failed = finished
        finished.follow([queued(b, 95)], finished: [a], at: start + .seconds(1))
        #expect(finished.fraction == 0.5)
        stopped.follow([queued(b, 95)], at: start + .seconds(1))
        #expect(stopped.fraction == 0)
        failed.follow([task(a, .failed(.buildFailed)), queued(b, 95)], at: start + .seconds(1))
        #expect(failed.fraction == 0)
    }

    @Test func aBuildWithoutAnEstimateWeighsAsMuchAsTheOthersAndNoneAtAllHasNoNumber() {
        var progress = CombinedProgress()
        progress.follow([queued(a, nil), task(b, .building(nil))], at: start)
        #expect(progress.fraction == nil)
        progress.follow([queued(a, 95), task(b, .building(nil))], at: start)
        progress.follow([task(b, .building(nil))], finished: [a], at: start + .seconds(1))
        #expect(progress.fraction == 0.5)
    }

    @Test func theDownloadCountsWhileTheGameStillBuilds() throws {
        var progress = CombinedProgress()
        let bytes = Int64(CombinedProgress.assumedBytesPerSecond) * 100
        progress.follow([task(a, running(a, 95).preparation, download: bytes)], at: start)
        for second in stride(from: 2, through: 94, by: 2) {
            progress.follow([task(a, running(a, 95 - second).preparation, download: bytes)], at: start + .seconds(second))
        }
        let built = try #require(progress.fraction)
        #expect(abs(built - 0.47) < 0.02)
        progress.follow([task(a, .downloading(TransferProgress(toDownload: bytes)), download: bytes)], at: start + .seconds(95))
        #expect(try #require(progress.fraction) < 0.5)
    }

    @Test func aBuildFoundHalfwayStartsHalfwayAndTimeAsleepIsNoWork() throws {
        var progress = CombinedProgress()
        progress.follow([running(a, 1000, overall: 0.5)], at: start)
        let found = try #require(progress.fraction)
        #expect(abs(found - 0.5) < 0.01)
        progress.follow([running(a, 990, overall: 0.5)], at: start + .seconds(8 * 3600))
        #expect(try #require(progress.fraction) < found + 0.01)
    }

    @Test func downloadsAreListedInTheOrderTheyAreTakenUp() {
        let rows = [("Alpha", queued(a, nil, ahead: 2)), ("Beta", queued(b, nil, ahead: 1)), ("Gamma", running(c, 60)), ("Delta", task("d", .placing)), ("Aaa", task("e", .failed(.buildFailed)))].map { name, task in
            DownloadsList.Row(id: task.title, name: name, state: .preparing(task.preparation))
        }
        #expect(DownloadsList(preparing: rows, games: []).installs.map(\.name) == ["Delta", "Gamma", "Beta", "Alpha", "Aaa"])
    }
}
