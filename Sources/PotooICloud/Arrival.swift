import Foundation

enum Arrival {
    static func wait(for wakes: AsyncStream<Void>, patience: Duration, until isDone: () throws -> Bool) async throws -> Bool {
        if try isDone() { return true }
        let (looks, look) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let relay = Task {
            for await _ in wakes { look.yield() }
        }
        let clock = Task {
            try? await Task.sleep(for: patience)
            look.finish()
        }
        defer {
            relay.cancel()
            clock.cancel()
        }
        for await _ in looks where try isDone() { return true }
        try Task.checkCancellation()
        return try isDone()
    }
}
