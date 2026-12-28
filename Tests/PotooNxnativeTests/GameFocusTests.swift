import Foundation
import PotooInterface
import Synchronization
import Testing
@testable import PotooNxnative

@Suite struct GameFocusTests {
    @Test func anOverlayThatSuspendsTakesTheGameToTheBackgroundAndBack() {
        var focus = GameFocus()
        #expect(focus.suspend(true) == [0, 1])
        #expect(focus.suspend(false) == [2, 3])
        #expect(focus.level == .active)
    }

    @Test func anEndingGameIsNotWokenByTheClosingOverlayOrTheScene() {
        var focus = GameFocus()
        _ = focus.suspend(true)
        focus.end()
        #expect(focus.suspend(false).isEmpty)
        for event: GameFocus.Event in [0, 1, 2, 3] {
            #expect(focus.scene(event).isEmpty)
        }
    }

    @Test func anOverlayOverARoomGameLeavesItsFocusAlone() {
        var focus = GameFocus()
        #expect(focus.suspend(false).isEmpty)
    }

    @Test func leavingTheAppUnderASuspendingOverlayChangesNothingUntilItCloses() {
        var focus = GameFocus()
        _ = focus.suspend(true)
        for event: GameFocus.Event in [0, 1, 2, 3] {
            #expect(focus.scene(event).isEmpty)
        }
        #expect(focus.suspend(false) == [2, 3])
    }

    @Test func closingTheOverlayWhileTheAppIsAwayKeepsTheGameThere() {
        var focus = GameFocus()
        _ = focus.suspend(true)
        _ = focus.scene(0)
        _ = focus.scene(1)
        #expect(focus.suspend(false).isEmpty)
        #expect(focus.scene(2) == [2])
        #expect(focus.scene(3) == [3])
    }

    @Test func theScenesOwnLifecyclePassesThrough() {
        var focus = GameFocus()
        #expect([0, 1, 2, 3].flatMap { focus.scene($0) } == [0, 1, 2, 3])
    }

    @Test func theMenuButtonReachesTheSessionsSubscribers() async throws {
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        let requests = session.overlayRequests()
        session.requestOverlay()
        var iterator = requests.makeAsyncIterator()
        #expect(await iterator.next() != nil)
    }

    @Test func anAmiiboScanSaysWhyItDidntGoOnTheReader() async throws {
        struct Reader: GameControl {
            let processID: Int32? = nil
            let answer: AmiiboScan
            func stop() {}
            func scanAmiibo(_ path: String) async -> AmiiboScan? { answer }
        }
        let dump = URL(fileURLWithPath: "/tmp/figure.bin")
        for (answer, expected) in [(AmiiboScan.notADump, Reason.malformed.with(["amiibo": "figure.bin"])), (.readerBusy, .busy)] {
            let session = NxnativeSession(id: SessionID.random(), base: 0)
            session.attach(Reader(answer: answer))
            await #expect(throws: expected) { try await session.send(.scanAmiibo(dump)) }
        }
        let placed = NxnativeSession(id: SessionID.random(), base: 0)
        placed.attach(Reader(answer: .placed))
        try await placed.send(.scanAmiibo(dump))
        let mac = NxnativeSession(id: SessionID.random(), base: 0)
        mac.attach(AdoptedGame(pid: nil))
        await #expect(throws: Reason.unsupported.with(["command": "scan-amiibo"])) { try await mac.send(.scanAmiibo(dump)) }
    }

    @Test func aGameInItsOwnProcessScansAnAmiiboOverItsCommandLine() async throws {
        let dump = URL(fileURLWithPath: "/tmp/Shared Files/Made Up (0123000000450702).bin")
        struct Told: GameControl {
            let processID: Int32? = nil
            let answer: @Sendable (String) -> String
            func stop() {}
            func command(_ line: String, patience: Duration) async -> String? { answer(line) }
        }
        let asked = Mutex<[String]>([])
        func game(answering answer: String) -> NxnativeSession {
            let session = NxnativeSession(id: SessionID.random(), base: 0)
            session.attach(Told { line in
                asked.withLock { $0.append(line) }
                return answer
            })
            return session
        }
        try await game(answering: "ok\n").send(.scanAmiibo(dump))
        for (answer, expected) in [("err busy\n", Reason.busy), ("err not-amiibo\n", Reason.malformed.with(["amiibo": dump.lastPathComponent])), ("err unknown\n", Reason.unsupported.with(["command": "scan-amiibo"]))] {
            await #expect(throws: expected) { try await game(answering: answer).send(.scanAmiibo(dump)) }
        }
        #expect(asked.withLock { $0 } == Array(repeating: "amiibo scan \(dump.path)", count: 4))
        let session = game(answering: "ok\n")
        await #expect(throws: Reason.malformed.with(["amiibo": "two\nlines.bin"])) { try await session.send(.scanAmiibo(URL(fileURLWithPath: "/tmp/two\nlines.bin"))) }
    }

    @Test func aGameThatCantTakeScreenshotsSaysSo() async throws {
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        session.attach(AdoptedGame(pid: nil))
        await #expect(throws: Reason.unsupported.with(["command": "screenshot"])) { try await session.send(.screenshot) }
    }
}
