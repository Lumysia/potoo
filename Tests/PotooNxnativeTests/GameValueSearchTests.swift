import Foundation
import PotooInterface
import Synchronization
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

private final class ScriptedGame: Sendable {
    private let script: Mutex<[(request: String, answer: String?)]>

    init(_ script: [(String, String?)]) {
        self.script = Mutex(script.map { (request: $0.0, answer: $0.1) })
    }

    var search: GameValueSearch {
        GameValueSearch { [self] request in
            script.withLock { script in
                guard let next = script.first, next.request == request else {
                    Issue.record("unexpected request \(request), expected \(script.first?.request ?? "none")")
                    return "err unknown\n"
                }
                script.removeFirst()
                return next.answer
            }
        }
    }

    var isDone: Bool { script.withLock(\.isEmpty) }
}

struct GameValueSearchTests {
    @Test
    func typedValuesBecomeTheEnginesTypes() throws {
        func type(_ text: String, _ kind: ValueKind) throws -> String { try GameLines.Typed(text, as: kind).type }
        #expect(try type("200", .whole8) == "u8")
        #expect(try type("-3", .whole8) == "i8")
        #expect(try type("50000", .whole16) == "u16")
        #expect(try type("100", .whole32) == "i32")
        #expect(try type("3000000000", .whole32) == "u32")
        #expect(try type("-1", .whole64) == "i64")
        #expect(try type("18446744073709551615", .whole64) == "u64")
        #expect(try type("12.5", .decimal32) == "f32")
        #expect(try type("12,5", .decimal64) == "f64")
        for (text, kind) in [("256", ValueKind.whole8), ("-129", .whole8), ("1.5", .whole32), ("", .whole32), ("twelve", .decimal32), ("0x10", .whole32), ("nan", .decimal32), ("4294967296", .whole32)] {
            #expect(throws: Reason.valueInvalid) { try GameLines.Typed(text, as: kind) }
        }
    }

    @Test
    func aDecimalEqualsWithinHalfOfItsLastTypedDigit() throws {
        #expect(try GameLines.Typed("12.5", as: .decimal32).operand(for: .equal) == "12.5 0.05")
        #expect(try GameLines.Typed("100", as: .decimal32).operand(for: .notEqual) == "100.0 0.5")
        #expect(try GameLines.Typed("0.125", as: .decimal64).operand(for: .equal) == "0.125 0.0005")
        #expect(try GameLines.Typed("12.5", as: .decimal32).operand(for: .greater) == "12.5")
        #expect(try GameLines.Typed("1e3", as: .decimal32).operand(for: .equal) == "1000.0")
        #expect(try GameLines.Typed("7", as: .whole32).operand(for: .equal) == "7")
    }

    @Test
    func searchesNarrowsAndListsInTheEnginesLines() async throws {
        let game = ScriptedGame([
            ("scan state", "ok none 0 0\n"),
            ("scan first i32 eq 100", "ok 2 2 4096 0\n"),
            ("scan state", "ok i32 2 2\n"),
            ("scan next decreased", "ok 1 1 8 0\n"),
            ("scan state", "ok i32 1 1\n"),
            ("scan next eq 90", "ok 1 1 4 0\n"),
            ("scan state", "ok i32 1 1\n"),
            ("scan list 0 50", "ok 2\nheap 2a0 90 88\nmain 4010 90 ?\n"),
            ("scan reset", "ok\n"),
        ])
        let search = game.search
        #expect(try await search.state() == nil)
        #expect(try await search.search(.whole32, .equal, value: "100") == ValueSearchState(kind: .whole32, found: 2, kept: 2))
        #expect(try await search.narrow(.decreased, value: "ignored") == ValueSearchState(kind: .whole32, found: 1, kept: 1))
        #expect(try await search.narrow(.equal, value: " 90 ").kept == 1)
        #expect(try await search.places(from: 0, count: 50) == [
            FoundPlace(id: "heap+2a0", isFixed: false, matched: "90", current: "88"),
            FoundPlace(id: "main+4010", isFixed: true, matched: "90", current: nil),
        ])
        try await search.reset()
        #expect(game.isDone)
    }

    @Test
    func decimalsReadAsThePlayerTypedThem() async throws {
        let game = ScriptedGame([
            ("scan first f32 eq 12.5 0.05", "ok 1 1 4096 0\n"),
            ("scan state", "ok f32 1 1\n"),
            ("scan list 0 5", "ok 1\nheap 300 12.4998999 12.5\n"),
            ("holds", "ok 1\nf32 heap 300 12.5\n"),
        ])
        let search = game.search
        _ = try await search.search(.decimal32, .equal, value: "12.5")
        #expect(try await search.places(from: 0, count: 5) == [FoundPlace(id: "heap+300", isFixed: false, matched: "12.4999", current: "12.5")])
        #expect(try await search.held() == [HeldPlace(id: "heap+300", kind: .decimal32, value: "12.5")])
        #expect(game.isDone)
    }

    @Test
    func writesHoldsAndReleasesAPlace() async throws {
        let game = ScriptedGame([
            ("write i32 heap 2a0 999", "ok\n"),
            ("hold u8 main 4010 200", "ok\n"),
            ("release main 4010", "ok\n"),
            ("write i32 heap 2a0 1", "err place\n"),
            ("hold i32 heap 2a0 1", "err full\n"),
        ])
        let search = game.search
        try await search.write("999", as: .whole32, to: "heap+2a0")
        try await search.hold("200", as: .whole8, at: "main+4010")
        try await search.release("main+4010")
        await #expect(throws: Reason.placeGone) { try await search.write("1", as: .whole32, to: "heap+2a0") }
        await #expect(throws: Reason.busy) { try await search.hold("1", as: .whole32, at: "heap+2a0") }
        await #expect(throws: Reason.placeGone) { try await search.write("1", as: .whole32, to: "stack+10") }
        await #expect(throws: Reason.valueInvalid) { try await search.write("x", as: .whole32, to: "heap+2a0") }
        let narrowing = ScriptedGame([("scan state", "ok i32 9000000 0\n"), ("scan next increased", "err too-many\n")])
        await #expect(throws: Reason.tooManyPlaces) { try await narrowing.search.narrow(.increased, value: "") }
        #expect(game.isDone)
    }

    @Test
    func aGameThatIsGoneEndsTheSearch() async {
        let search = GameValueSearch { _ in nil }
        await #expect(throws: Reason.sessionEnded) { try await search.state() }
        await #expect(throws: Reason.sessionEnded) { try await GameValueSearch { _ in "err no-game\n" }.held() }
        #expect(await GameValueSearch.isSpoken { _ in nil } == false)
        #expect(await GameValueSearch.isSpoken { _ in "ok 1 2222222222222222\n" })
        #expect(await GameValueSearch.isSpoken { _ in "ok 2 2222222222222222\n" } == false)
    }

    @Test
    func aPlaceAndValueBecomeACheatLine() throws {
        let search = GameValueSearch { _ in nil }
        #expect(try search.cheatCode(holding: "999", as: .whole32, at: "heap+12ab34") == "04100000 0012AB34 000003E7")
        #expect(try search.cheatCode(holding: "200", as: .whole8, at: "main+4010") == "01000000 00004010 000000C8")
        #expect(try search.cheatCode(holding: "-2", as: .whole16, at: "main+4010") == "02000000 00004010 0000FFFE")
        #expect(try search.cheatCode(holding: "1234605616436508552", as: .whole64, at: "heap+1200000208") == "08100012 00000208 11223344 55667788")
        #expect(try search.cheatCode(holding: "1.5", as: .decimal32, at: "heap+20c") == "04100000 0000020C 3FC00000")
        #expect(try search.cheatCode(holding: "-2.5", as: .decimal64, at: "main+4300") == "08000000 00004300 C0040000 00000000")
        #expect(throws: Reason.placeGone) { try search.cheatCode(holding: "1", as: .whole32, at: "elsewhere+10") }
    }

    @Test
    func aGameInItsOwnProcessAnswersOverItsSocket() async throws {
        let folder = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let socket = ControlSocket(session: SessionID(rawValue: UUID().uuidString), in: folder)
        #expect(socket.path == ControlSocket(path: socket.path).path)
        #expect(socket.path.utf8.count < 60)
        #expect(await socket.ask("hello") == nil)
        let listener = try LineServer(path: socket.path) { request in request == "holds" ? "ok 2\nu8 main 10 1\nu8 main 11 2\n" : "err unknown\n" }
        defer { listener.stop() }
        #expect(await socket.ask("holds") == "ok 2\nu8 main 10 1\nu8 main 11 2\n")
        #expect(await socket.ask("frobnicate") == "err unknown\n")
        let hung = try LineServer(path: socket.path + "-hung") { _ in
            Thread.sleep(forTimeInterval: 3)
            return "ok\n"
        }
        defer { hung.stop() }
        let asked = ContinuousClock.now
        #expect(await ControlSocket(path: socket.path + "-hung").ask("holds", patience: .milliseconds(200)) == nil)
        #expect(ContinuousClock.now - asked < .seconds(2))
        socket.remove()
        #expect(await socket.ask("holds") == nil)
    }

    @Test
    func whatIsSaidOftenKeepsItsConnectionUntilTheGameClosesIt() async throws {
        let path = ControlSocket(session: SessionID(rawValue: UUID().uuidString), in: URL(fileURLWithPath: "/tmp", isDirectory: true)).path
        let connections = Mutex(0)
        let kept = KeptControl(path: path)
        #expect(await kept.ask("guest 1 off") == nil)
        let game = try LineServer(path: path, answersPerConnection: 3, connected: { connections.withLock { $0 += 1 } }) { _ in "ok 2\n" }
        defer { game.stop() }
        for _ in 0..<5 { #expect(await kept.ask("guest 1 off") == "ok 2\n") }
        #expect(connections.withLock { $0 } == 2)
        ControlSocket(path: path).remove()
    }
}
