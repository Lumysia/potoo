import Foundation
import PotooInterface

public actor FakeSystemCalls: SystemCalls {
    public private(set) var shown: [SystemCall] = []
    public private(set) var connected: Set<UUID> = []
    public private(set) var muted: Set<UUID> = []
    public private(set) var ended: [UUID: SystemCallEnd] = [:]
    public private(set) var started: Set<UUID> = []
    public private(set) var answered: Set<UUID> = []
    public private(set) var stays = 0
    private var refusal: Reason?
    private var listener: AsyncStream<SystemCallEvent>.Continuation?
    private var listeners = 0
    private var waiting: [SystemCallEvent] = []

    public init() {}

    public func events() async -> AsyncStream<SystemCallEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: SystemCallEvent.self)
        listener?.finish()
        listeners += 1
        let number = listeners
        listener = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.stopListening(number) } }
        for event in waiting { continuation.yield(event) }
        waiting = []
        return stream
    }

    public func ring(_ call: SystemCall) async throws(Reason) {
        if let refusal { throw refusal }
        if !shown.contains(where: { $0.id == call.id }) { shown.append(call) }
    }

    public func start(_ call: SystemCall) async throws(Reason) {
        if let refusal { throw refusal }
        shown.append(call)
        started.insert(call.id)
    }

    public func answer(_ call: UUID) async {
        answered.insert(call)
    }

    public func connected(_ call: UUID) async { connected.insert(call) }

    public func mute(_ call: UUID, _ isMuted: Bool) async {
        if isMuted { muted.insert(call) } else { muted.remove(call) }
    }

    public func end(_ call: UUID, as end: SystemCallEnd) async {
        shown.removeAll { $0.id == call }
        ended[call] = end
    }

    public func stay(for work: @escaping @Sendable () async -> Void) async {
        stays += 1
        Task { await work() }
    }

    // MARK: What the system does

    public func refuse(_ reason: Reason?) { refusal = reason }

    /// The extension reported a call, which rings at once.
    public func report(_ call: SystemCall) {
        shown.append(call)
        send(.reported(call))
    }

    /// The person uses a button; returns whether the app says it worked.
    public func ask(_ action: SystemCallRequest.Action, of call: UUID) async -> Bool {
        let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
        send(.asked(SystemCallRequest(call: call, action: action) { answer.yield($0) }))
        for await isDone in answers {
            if isDone, action == .end { shown.removeAll { $0.id == call } }
            return isDone
        }
        return false
    }

    public func reset() {
        shown = []
        send(.reset)
    }

    private func stopListening(_ number: Int) {
        if number == listeners { listener = nil }
    }

    public func switchAudio(on isOn: Bool) { send(.audio(isOn: isOn)) }

    private func send(_ event: SystemCallEvent) {
        if let listener { listener.yield(event) } else { waiting.append(event) }
    }
}
