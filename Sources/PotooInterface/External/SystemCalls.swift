import Foundation

/// A voice call as the system's own call screen shows it. The notification extension hands the
/// same value to the system when it reports a call to a Potoo that isn't running.
public struct SystemCall: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Who or which group calls.
    public var name: String
    /// The app's link to the chat it is in.
    public var link: URL
    public var player: PlayerID
    /// Until when it rings if nobody answers.
    public var until: Date

    public init(id: UUID, name: String, link: URL, player: PlayerID, until: Date) {
        self.id = id
        self.name = name
        self.link = link
        self.player = player
        self.until = until
    }

    private static let key = "call"

    /// What the extension gives the system, which gives it to the app.
    public func payload() throws(Reason) -> [String: String] {
        [Self.key: String(decoding: try Wire.encode(self), as: UTF8.self)]
    }

    public init(payload: [AnyHashable: Any]) throws(Reason) {
        guard let text = payload[Self.key] as? String else { throw .malformed }
        self = try Wire.decode(Self.self, from: Data(text.utf8))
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
    /// The extension reported this call, and it rings already.
    case reported(SystemCall)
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
    /// What happened since nobody listened comes first. One listener at a time.
    func events() async -> AsyncStream<SystemCallEvent>
    /// Rings for a call that came in, which is nothing new to the system when the extension
    /// reported it under the same id. Fails when the system refuses, as in a Focus.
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

extension SystemCalls {
    /// Ends every call that comes in, for as long as nobody is here who could take one.
    public func turnAway() async {
        for await event in await events() {
            switch event {
            case .reported(let call): await end(call.id, as: .failed)
            case .asked(let request):
                if request.action != .end { await end(request.call, as: .failed) }
                await request.finish(request.action == .end)
            case .audio, .reset: break
            }
        }
    }
}
