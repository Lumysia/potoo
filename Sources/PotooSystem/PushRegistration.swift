#if os(iOS)
import PotooInterface
import UIKit

/// Asks the system for the address Apple's notification service has for this device. The answer
/// comes to the app's delegate, which passes it on here.
@MainActor
public final class PushRegistration {
    public static let shared = PushRegistration()
    private static let log = Log("push")

    private var listeners: [UUID: AsyncStream<Data>.Continuation] = [:]

    func tokens() -> AsyncStream<Data> {
        let (stream, listener) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listeners[id] = listener
        listener.onTermination = { _ in Task { @MainActor in self.listeners[id] = nil } }
        refresh()
        return stream
    }

    /// Asks again, which also makes the app look at the player's permission again.
    public func refresh() {
        if !listeners.isEmpty { UIApplication.shared.registerForRemoteNotifications() }
    }

    public func arrived(_ token: Data) {
        for listener in listeners.values { listener.yield(token) }
    }

    public func failed(_ error: any Error) {
        Self.log.problem("step=register reason=\(Reason(error).code)")
    }
}
#endif
