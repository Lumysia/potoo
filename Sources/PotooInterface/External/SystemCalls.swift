import Foundation

/// A voice call as the system's own call screen shows it.
public struct SystemCall: Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Who or which group calls.
    public var name: String
    /// The app's link to the chat it is in.
    public var link: URL
    /// Until when it rings if nobody answers.
    public var until: Date

    public init(id: UUID = UUID(), name: String, link: URL, until: Date) {
        self.id = id
        self.name = name
        self.link = link
        self.until = until
    }
}

/// What the person did on the system's call screen. It waits for `finish`, and shows a failure
/// when told that it didn't work.
public struct SystemCallRequest: Sendable {
    public enum Action: Hashable, Sendable {
        case answer
        case end
        case mute(Bool)
    }

    public var call: UUID
    public var action: Action
    public var finish: @Sendable (_ isDone: Bool) async -> Void

    public init(call: UUID, action: Action, finish: @escaping @Sendable (Bool) async -> Void) {
        self.call = call
        self.action = action
        self.finish = finish
    }
}

public enum SystemCallEvent: Sendable {
    case asked(SystemCallRequest)
    /// The system switched the audio session for calls on or off. Only it may do that.
    case audio(isOn: Bool)
    /// The system dropped every call it had.
    case reset
}

public enum SystemCallEnd: Hashable, Sendable {
    case over
    case answeredElsewhere
    case unanswered
    case failed
}

/// The system's own call screen, for one call at a time.
public protocol SystemCalls: Sendable {
    /// One listener at a time.
    func events() async -> AsyncStream<SystemCallEvent>
    /// Rings for a call that came in. Fails when the system refuses, as in a Focus.
    func ring(_ call: SystemCall) async throws(Reason)
    /// Shows a call that Potoo itself started or joined.
    func start(_ call: SystemCall) async throws(Reason)
    /// A ringing call was answered in Potoo.
    func answer(_ call: UUID) async
    func connected(_ call: UUID) async
    func mute(_ call: UUID, _ isMuted: Bool) async
    func end(_ call: UUID, as end: SystemCallEnd) async
    /// Keeps Potoo running for `work`, which goes on after the call it was started for is over.
    func stay(for work: @escaping @Sendable () async -> Void) async
}
