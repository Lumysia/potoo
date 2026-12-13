extension Task where Failure == Never {
    /// The task's value, or nil once the waiting task is cancelled. Awaiting `value` directly
    /// ignores the waiter's cancellation, so a stuck task would hold its waiter forever.
    func valueUnlessCancelled() async -> Success? {
        let (stream, continuation) = AsyncStream.makeStream(of: Success.self)
        let forward = Task<Void, Never> {
            continuation.yield(await value)
            continuation.finish()
        }
        defer { forward.cancel() }
        for await result in stream {
            return result
        }
        return nil
    }
}
