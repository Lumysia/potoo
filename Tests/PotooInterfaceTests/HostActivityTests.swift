import Foundation
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct HostActivityTests {
    static func activity(_ states: HostJob.State...) -> HostActivity {
        HostActivity(jobs: states.enumerated().map { index, state in
            HostJob(id: "\(index)", kind: .game, state: state, title: TitleID("lantern"), name: "Lantern Valley", platform: .macOS, engine: BuildEngine(engine: "nxnative", commit: "abc1234"), created: Date(timeIntervalSince1970: 1))
        })
    }

    @Test func onlyARunningJobIsABuildGoingOn() {
        #expect(Self.activity(.queued, .running).isBuilding)
        #expect(!Self.activity(.queued, .built, .failed, .cancelled).isBuilding)
        #expect(!HostActivity().isBuilding)
    }

    @Test func waitingEndsWithTheLastBuild() async {
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        var reads = [Self.activity(.running), Self.activity(.queued, .running), Self.activity(.built)]
        let last = reads.count
        for _ in 0 ..< last { change.yield() }
        await HostActivity.buildsEnd(changes) { reads.removeFirst().isBuilding }
        #expect(reads.isEmpty)
    }

    @Test func nothingIsWaitedForWhenNoBuildRuns() async {
        let (changes, _) = AsyncStream.makeStream(of: Void.self)
        await HostActivity.buildsEnd(changes) { false }
    }
}
