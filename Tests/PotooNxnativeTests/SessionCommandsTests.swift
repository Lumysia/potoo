import Foundation
import PotooInterface
import Synchronization
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct SessionCommandsTests {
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

    @Test func aGuestsControllerGoesToTheGameAsOneLine() async throws {
        struct Told: GameControl {
            let processID: Int32? = nil
            let answer: @Sendable (String) -> String?
            func stop() {}
            func command(_ line: String, patience: Duration) async -> String? { answer(line) }
        }
        let asked = Mutex<[String]>([])
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        session.attach(Told { line in asked.withLock { $0.append(line) }; return "ok 2\n" })
        try await session.send(.guest(1, PadState(buttons: [.right, .leftTrigger, .dpadDown], leftStick: .init(x: -5, y: 6), rightStick: .init(x: 0, y: .min))))
        try await session.send(.guest(1, nil))
        #expect(asked.withLock { $0 } == ["guest 1 8101 -5 6 0 -32767", "guest 1 off"])
        for (answer, expected) in [("err full\n", Reason.busy), ("err unknown\n", .engineTooOldForGuests), (nil, .sessionEnded)] as [(String?, Reason)] {
            let refusing = NxnativeSession(id: SessionID.random(), base: 0)
            refusing.attach(Told { _ in answer })
            await #expect(throws: expected) { try await refusing.send(.guest(1, nil)) }
        }
    }

    @Test func aGameThatCantTakeScreenshotsSaysSo() async throws {
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        session.attach(AdoptedGame(pid: nil))
        await #expect(throws: Reason.unsupported.with(["command": "screenshot"])) { try await session.send(.screenshot) }
    }
}
