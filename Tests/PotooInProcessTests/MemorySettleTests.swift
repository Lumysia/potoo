import Foundation
import Synchronization
import Testing
@testable import PotooInProcess

@Suite struct MemorySettleTests {
    private final class Script: Sendable {
        let values: Mutex<[Int]>
        let slept = Mutex<Duration>(.zero)

        init(_ values: [Int]) {
            self.values = Mutex(values)
        }

        func next() -> Int {
            values.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
        }
    }

    private func run(_ readings: [Int], cap: Duration = .seconds(5)) async -> (readings: [Int], slept: Duration) {
        let script = Script(readings)
        let taken = await MemorySettle(cap: cap).wait(reading: { script.next() }, sleep: { duration in script.slept.withLock { $0 += duration } })
        return (taken, script.slept.withLock { $0 })
    }

    @Test func aSteadyReadingStartsAfterOneInterval() async {
        let result = await run([900, 900])
        #expect(result.readings == [900, 900])
        #expect(result.slept == .milliseconds(500))
    }

    @Test func aRisingReadingWaitsUntilItStopsRising() async {
        let result = await run([500, 800, 1100, 1100])
        #expect(result.readings == [500, 800, 1100, 1100])
        #expect(result.slept == .milliseconds(1500))
    }

    @Test func aReadingThatKeepsRisingStopsAtTheCap() async {
        let result = await run(Array(stride(from: 100, through: 5000, by: 100)))
        #expect(result.slept == .seconds(5))
        #expect(result.readings.count == 11)
    }

    @Test func aFallingReadingCountsAsSettled() async {
        let result = await run([900, 700])
        #expect(result.slept == .milliseconds(500))
    }
}
