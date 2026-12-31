import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface
import Synchronization

public final class FakeVoice: Voice {
    private struct State {
        var call: RunningCall?
        var company = CallCompany()
        var isAudioOn = false
    }

    private let state = Mutex(State())
    private let hub = EventHub<RunningCall?>()
    private let companyHub = EventHub<CallCompany>()

    public init() {}

    public var call: RunningCall? { state.withLock { $0.call } }
    public var isAudioOn: Bool { state.withLock { $0.isAudioOn } }

    public var running: AsyncStream<RunningCall?> {
        let changes = hub.subscribe()
        let now = call
        return AsyncStream { continuation in
            let task = Task {
                continuation.yield(now)
                for await change in changes { continuation.yield(change) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public var company: AsyncStream<CallCompany> {
        let changes = companyHub.subscribe()
        let now = state.withLock { $0.company }
        return AsyncStream { continuation in
            let task = Task {
                continuation.yield(now)
                for await change in changes { continuation.yield(change) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Who is in the call from now on.
    public func gather(_ company: CallCompany) {
        state.withLock { $0.company = company }
        companyHub.send(company)
    }

    public func join(_ place: CallPlace, isMuted: Bool) async { show(RunningCall(place: place, phase: .connecting, isMuted: isMuted)) }

    public func leave() async { end(nil) }

    public func setMuted(_ isMuted: Bool) async {
        guard var call else { return }
        call.isMuted = isMuted
        show(call)
    }

    public func audioActivated() async { state.withLock { $0.isAudioOn = true } }

    public func audioDeactivated() async { state.withLock { $0.isAudioOn = false } }

    /// The others are reached.
    public func connect() {
        guard var call else { return }
        call.phase = .connected
        show(call)
    }

    public func end(_ reason: Reason?) {
        guard var call else { return }
        call.phase = .ended(reason)
        show(call)
        show(nil)
        gather(CallCompany())
    }

    /// Another call can't be joined, so the one before goes on.
    public func refuse(_ place: CallPlace, _ reason: Reason) {
        hub.send(RunningCall(place: place, phase: .ended(reason), isMuted: true))
        hub.send(call)
    }

    private func show(_ call: RunningCall?) {
        state.withLock { $0.call = call }
        hub.send(call)
    }
}
