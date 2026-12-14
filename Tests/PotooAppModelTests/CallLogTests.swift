@testable import PotooAppModel
import PotooFakes
import PotooInterface
import Testing

@Suite(.serialized)
struct CallLogTests {
    @Test func everyCallIsLoggedWithItsCallerOutcomeAndTime() async {
        let sink = FakeLogSink()
        Log.send(to: sink)
        defer { Log.send(to: nil) }

        _ = await attempt {}
        _ = await attempt { throw Reason.notFound }
        _ = await outcome { () async throws(Reason) -> Int in 1 }

        let lines = sink.lines.filter { $0.line.hasPrefix("CallLogTests.everyCallIsLoggedWithItsCallerOutcomeAndTime()") }
        #expect(lines.map(\.problem) == [false, true, false])
        #expect(lines.allSatisfy { $0.area == "calls" && $0.line.hasSuffix(" ms") })
        #expect(lines[1].line.contains("failed: \(Reason.notFound)"))
    }
}
