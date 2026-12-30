import PotooInterface
import Synchronization

public final class FakeSoundTesting: SoundTesting {
    private let result: Mutex<Result<SoundReading, Reason>>

    public init(_ result: Result<SoundReading, Reason>) {
        self.result = Mutex(result)
    }

    public var places: AsyncStream<SoundPlace> { AsyncStream { $0.yield(.speaker) } }

    public func testSound(_ step: @escaping @Sendable (SoundTestStep) -> Void) async throws(Reason) -> SoundReading {
        step(.quiet)
        return try result.withLock { $0 }.get()
    }
}
