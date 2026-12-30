import PotooInterface
import Synchronization

/// The one loaded engine either plays a game or looks into files.
package final class PSPEngineTurns: Sendable {
    private let turns = Turns<Everything>()
    private let isPlaying = Mutex(false)

    package init() {}

    /// Waits for a file that is being looked into.
    func play() async {
        await turns.take(.everything) { isPlaying.withLock { $0 = true } }
    }

    func rest() { isPlaying.withLock { $0 = false } }

    func read<T>(_ work: () async throws(Reason) -> T) async throws(Reason) -> T {
        try await turns.take(.everything) { () async throws(Reason) in
            guard !isPlaying.withLock({ $0 }) else { throw Reason.gameRunning }
            return try await work()
        }
    }
}
