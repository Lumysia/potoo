import BurrowCore
import PotooBurrow
import PotooInterface
import Synchronization

public final class FakeGameSharing: GameSharing {
    private let state = Mutex<(shown: Sharing, refusal: Reason?, watched: AsyncStream<SharedPicture>.Continuation?)>((Sharing(), nil, nil))
    private let hub = EventHub<Sharing>()

    public init() {}

    public var shown: Sharing { state.withLock { $0.shown } }

    public var sharing: AsyncStream<Sharing> {
        let changes = hub.subscribe()
        let now = shown
        return AsyncStream { continuation in
            let task = Task {
                continuation.yield(now)
                for await change in changes { continuation.yield(change) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func start() async throws(Reason) {
        if let refusal = state.withLock({ $0.refusal }) { throw refusal }
        change { $0.own = OwnShare(title: "0100000000010000") }
    }

    public func stop() async { change { $0.own = nil } }

    public func letPlay(_ viewer: PeerDevice, _ plays: Bool) async throws(Reason) {
        if let refusal = state.withLock({ $0.refusal }) { throw refusal }
        change { shown in
            if plays { shown.own?.players.insert(viewer) } else { shown.own?.players.remove(viewer) }
        }
    }

    /// Someone in the call watches the own game.
    public func join(_ viewer: PeerDevice) { change { $0.own?.viewers.append(viewer) } }

    public func watch(_ sharer: PeerDevice) async -> WatchedGame? {
        guard shown.offered.contains(where: { $0.from == sharer }) else { return nil }
        await stopWatching()
        let (pictures, picture) = AsyncStream.makeStream(of: SharedPicture.self)
        state.withLock { $0.watched = picture }
        return WatchedGame(pictures: pictures) {}
    }

    public func stopWatching() async {
        let watched = state.withLock { state in
            defer { state.watched = nil }
            return state.watched
        }
        watched?.finish()
    }

    /// What the others in the call share.
    public func offer(_ games: [SharedGame]) { change { $0.offered = games } }

    /// Starting fails with this from now on.
    public func refuse(_ reason: Reason?) { state.withLock { $0.refusal = reason } }

    private func change(_ body: (inout Sharing) -> Void) {
        let shown = state.withLock { state in
            body(&state.shown)
            return state.shown
        }
        hub.send(shown)
    }
}
