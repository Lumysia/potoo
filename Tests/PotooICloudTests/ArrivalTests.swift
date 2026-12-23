import Foundation
import Synchronization
import Testing
@testable import PotooICloud

@Suite struct ArrivalTests {
    @Test(.timeLimit(.minutes(1))) func aWakeEndsTheWaitOnceWhatWasMissingIsHere() async throws {
        let isHere = Mutex(false)
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self)
        let arriving = Task {
            wake.yield()
            isHere.withLock { $0 = true }
            wake.yield()
        }
        #expect(try await Arrival.wait(for: wakes, patience: .seconds(600)) { isHere.withLock { $0 } })
        await arriving.value
    }

    @Test func theLastLookIsWhenPatienceRunsOut() async throws {
        let looks = Mutex(0)
        let arrived = try await Arrival.wait(for: AsyncStream { _ in }, patience: .milliseconds(20)) {
            looks.withLock { $0 += 1; return $0 == 2 }
        }
        #expect(arrived)
        #expect(try await !Arrival.wait(for: AsyncStream { _ in }, patience: .milliseconds(20)) { false })
    }

    @Test func aFailedDownloadEndsTheWaitAtOnce() async {
        struct Failed: Error {}
        await #expect(throws: Failed.self) {
            try await Arrival.wait(for: AsyncStream { _ in }, patience: .seconds(600)) { throw Failed() }
        }
    }
}
