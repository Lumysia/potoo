import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

#if canImport(Glibc)
import Glibc
#endif

@Suite struct SessionLineTests {
    @Test func readsCompleteLinesAndSkipsWhatItCannotRead() {
        let text = """
        {"schema":1,"ev":"start","t":100.25,"pid":7,"title_id":"0100000000010000","version":null,"later":true}
        {"schema":2,"ev":"start","t":101,"pid":7}
        not json
        {"schema":1,"ev":"shaders_stale","t":102,"pid":7}
        {"schema":1,"ev":"commit","t":103,"pid":7,"user":1,"n":4,"hash":"ab12"}
        {"schema":1,"ev":"end","t":104,"pid":7,"outc
        """
        let (lines, consumed) = SessionLine.complete(in: Data(text.utf8))
        #expect(lines.map(\.event) == [.start, nil, .commit])
        #expect(lines.first?.time == Date(timeIntervalSince1970: 100.25))
        #expect(lines.first?.titleID == "0100000000010000")
        #expect(lines.last?.commitNumber == 4)
        #expect(consumed == text.utf8.count - #"{"schema":1,"ev":"end","t":104,"pid":7,"outc"#.utf8.count)
    }
}

@Suite struct SessionHistoryTests {
    private let facts = SessionFacts(session: "s1", title: "0100000000010000", gameBuild: "b1", buildRequest: "r1", commitBase: 0, created: Date(timeIntervalSince1970: 50))

    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    private func history(_ lines: [SessionLine]) -> SessionHistory { SessionHistory(lines) }

    @Test func quitAfterTheFirstFrameIsAnExit() {
        let history = history([.init(event: .start, time: at(100)), .init(event: .frame, time: at(105)), .init(event: .end, time: at(400), outcome: "quit")])
        #expect(history.outcome(exit: ExitRecord(kind: .exited, status: 0, at: at(402))) == .exited)
        let evidence = history.evidence(facts, heartbeat: at(390), exit: ExitRecord(kind: .exited, status: 0, at: at(402)))
        #expect(evidence.started == at(100))
        #expect(evidence.playable == at(105))
        #expect(evidence.ended == at(400))
        #expect(evidence.lastEvidence == at(402))
    }

    @Test func quitBeforeTheFirstFrameIsAnExitWithoutPlayTime() {
        let history = history([.init(event: .start, time: at(100)), .init(event: .end, time: at(130), outcome: "quit")])
        #expect(history.outcome(exit: nil) == .exited)
        #expect(history.playable == nil)
    }

    @Test func anEndBeforeTheFirstFrameIsAFailedLaunch() {
        for outcome in ["crash", "gpu_lost", "boot_failed"] {
            let history = history([.init(event: .start, time: at(100)), .init(event: .end, time: at(101), outcome: outcome, signal: 11)])
            guard case .launchFailed(let reason) = history.outcome(exit: nil) else {
                Issue.record("\(outcome) before a frame should fail the launch")
                continue
            }
            #expect(reason.code == Reason.launchFailed.code)
            #expect(reason.details["outcome"] == outcome)
        }
    }

    @Test func aCrashAfterTheFirstFrameIsACrash() {
        let lines: [SessionLine] = [.init(event: .start, time: at(100)), .init(event: .frame, time: at(101))]
        #expect(history(lines + [.init(event: .end, time: at(200), outcome: "crash", signal: 11)]).outcome(exit: nil) == .crashed(Reason.unexpected.with(["outcome": "crash", "signal": "11"])))
        #expect(history(lines + [.init(event: .end, time: at(200), outcome: "gpu_lost")]).outcome(exit: nil) == .gpuReclaimed)
    }

    @Test func withoutAnEndLineTheExitStatusDecides() {
        let played = history([.init(event: .start, time: at(100)), .init(event: .frame, time: at(101))])
        #expect(played.outcome(exit: ExitRecord(kind: .signalled, status: SIGKILL, at: at(300))) == .killed)
        #expect(played.outcome(exit: ExitRecord(kind: .exited, status: 128 + SIGKILL, at: at(300))) == .killed)
        #expect(played.outcome(exit: ExitRecord(kind: .exited, status: 70, at: at(300))) == .gpuReclaimed)
        #expect(played.outcome(exit: ExitRecord(kind: .exited, status: 134, at: at(300))) == .crashed(Reason.unexpected.with(["signal": "6"])))
        #expect(played.outcome(exit: nil) == nil)
        #expect(played.evidence(facts, heartbeat: at(250), exit: nil).lastEvidence == at(250))
    }

    @Test func commitsComeFromTheEnginesSnapshots() {
        let history = history([
            .init(event: .commit, time: at(109), user: 1, commitNumber: 1),
            .init(event: .snapshot, time: at(110), user: 1, commitNumber: 1, hash: "aa", snapshot: "1-1"),
            .init(event: .snapshot, time: at(120), user: 1, commitNumber: 2, snapshot: "1-2"),
            .init(event: .snapshot, time: at(125), user: 0, commitNumber: 1, hash: "dd", snapshot: "0-1"),
            .init(event: .snapshot, time: at(130), user: 9, commitNumber: 3, hash: "bb", snapshot: "9-3"),
        ])
        #expect(history.commits == [SaveCommit(part: .player(.primary), number: 1, digest: "aa", at: at(110)), SaveCommit(part: .device, number: 1, digest: "dd", at: at(125))])
        #expect(history.snapshots == [.player(.primary): [1: "1-1"], .device: [1: "0-1"]])
        #expect(SessionHistory([.init(event: .snapshot, time: at(110), user: 1, commitNumber: 1, hash: "aa", snapshot: "1-1")], base: 40).commits.map(\.number) == [41])
    }
}
