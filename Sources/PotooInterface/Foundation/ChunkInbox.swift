import Foundation
import Synchronization

/// The receiving half of a byte stream: chunks arrive in order, a nil marks the end, and one
/// reader takes them with `receive`. `end` drops what is waiting and wakes the reader, for a
/// stream closed both ways at once.
public final class ChunkInbox: Sendable {
    private struct State {
        var buffered: [Data?] = []
        var readers: [CheckedContinuation<Data?, Never>] = []
        var ended = false
    }

    private let state = Mutex(State())

    public init() {}

    public func arrive(_ chunk: Data?) {
        let reader = state.withLock { state -> CheckedContinuation<Data?, Never>? in
            guard !state.ended else { return nil }
            if chunk == nil { state.ended = true }
            guard !state.readers.isEmpty else {
                state.buffered.append(chunk)
                return nil
            }
            return state.readers.removeFirst()
        }
        reader?.resume(returning: chunk)
    }

    public func receive() async -> Data? {
        await withCheckedContinuation { reader in
            let ready = state.withLock { state -> Data?? in
                if !state.buffered.isEmpty { return .some(state.buffered.removeFirst()) }
                if state.ended { return .some(nil) }
                state.readers.append(reader)
                return nil
            }
            if let ready { reader.resume(returning: ready) }
        }
    }

    public func end() {
        let readers = state.withLock { state in
            state.ended = true
            state.buffered = []
            defer { state.readers = [] }
            return state.readers
        }
        for reader in readers { reader.resume(returning: nil) }
    }
}
