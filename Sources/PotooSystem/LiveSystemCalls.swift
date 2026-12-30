#if os(iOS)
import AVFAudio
import Foundation
@preconcurrency import LiveCommunicationKit
import PotooInterface
@preconcurrency import PushKit

/// The system's call screen. It is there from the launch on, since the system starts Potoo for a
/// call the extension reported and wants to see it reported at once, long before a player is open.
@MainActor
public final class LiveSystemCalls: NSObject, SystemCalls {
    public static let shared = LiveSystemCalls()
    /// How long after its time a reported call may ring on for a player who never opened.
    private static let patience: TimeInterval = 5
    private static let teardown = Duration.seconds(2)
    private static let log = Log("calls")

    private let manager = ConversationManager(configuration: ConversationManager.Configuration(
        ringtoneName: nil, iconTemplateImageData: nil, maximumConversationGroups: 1, maximumConversationsPerConversationGroup: 1,
        includesConversationInRecents: false, supportsVideo: false, supportedHandleTypes: [.generic]
    ))
    private let pushes = PKPushRegistry(queue: .main)
    private var listener: AsyncStream<SystemCallEvent>.Continuation?
    private var waiting: [SystemCallEvent] = []
    private var answered: Set<UUID> = []
    /// What Potoo asked of the system itself, which comes back like a button someone used.
    private var own: Set<UUID> = []
    private var listeners = 0
    /// Calls the system is being told of, which it may show, and the person answer, before it says so.
    private var arriving: [UUID: SystemCall] = [:]
    private var leaving: Set<UUID> = []
    private var isAudioOn = false

    /// Nil in a copy that doesn't declare calls to the system, which has no voice to take them.
    public static var ofThisCopy: LiveSystemCalls? {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return modes?.contains("voip") == true ? shared : nil
    }

    public func install() {
        manager.delegate = self
        pushes.delegate = self
        pushes.desiredPushTypes = [.voIP]
    }

    @MainActor public func events() async -> AsyncStream<SystemCallEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: SystemCallEvent.self)
        listener?.finish()
        listeners += 1
        let number = listeners
        listener = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.stopListening(number) } }
        for event in waiting { continuation.yield(event) }
        waiting = []
        return stream
    }

    private func stopListening(_ number: Int) {
        if number == listeners { listener = nil }
    }

    @MainActor public func ring(_ call: SystemCall) async throws(Reason) {
        guard conversation(call.id) == nil else { return }
        await settle()
        do {
            try await manager.reportNewIncomingConversation(uuid: call.id, update: Self.update(call))
        } catch {
            throw Reason(error)
        }
    }

    /// The extension may have reported the call by now; then it is there to be answered.
    @MainActor public func start(_ call: SystemCall) async throws(Reason) {
        answered.insert(call.id)
        if conversation(call.id) != nil { return await answer(call.id) }
        await settle(untilQuiet: true)
        do {
            try await manager.perform([StartConversationAction(conversationUUID: call.id, handles: [Self.handle(call)], isVideo: false)])
        } catch {
            answered.remove(call.id)
            throw Reason(error)
        }
    }

    /// A call that just ended holds the system's only place, and its sound, for a moment longer.
    private func settle(untilQuiet: Bool = false) async {
        let end = ContinuousClock.now + Self.teardown
        while ContinuousClock.now < end {
            leaving.formIntersection(manager.conversations.map(\.uuid))
            if leaving.isEmpty, !(untilQuiet && isAudioOn) { return }
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
        }
        Self.log.problem("phase=teardown")
    }

    @MainActor public func answer(_ call: UUID) async {
        await perform(JoinConversationAction(conversationUUID: call))
    }

    @MainActor public func connected(_ call: UUID) async {
        report(.conversationConnected(Date()), for: call)
    }

    @MainActor public func mute(_ call: UUID, _ isMuted: Bool) async {
        await perform(MuteConversationAction(conversationUUID: call, isMuted: isMuted))
    }

    @MainActor public func end(_ call: UUID, as end: SystemCallEnd) async {
        answered.remove(call)
        leaving.insert(call)
        let reason: Conversation.EndedReason = switch end {
        case .over: .remoteEnded
        case .answeredElsewhere: .joinedElsewhere
        case .unanswered: .unanswered
        case .failed: .failed
        }
        report(.conversationEnded(Date(), reason), for: call)
    }

    @MainActor public func stay(for work: @escaping @Sendable () async -> Void) async {
        let time = BackgroundTime("tell the other devices")
        Task {
            await work()
            time.end()
        }
    }

    private func perform(_ action: ConversationAction) async {
        own.insert(action.uuid)
        do {
            try await manager.perform([action])
        } catch {
            own.remove(action.uuid)
            Self.log.problem("phase=perform reason=\(Reason(error).code)")
        }
    }

    private func report(_ event: Conversation.Event, for call: UUID) {
        guard let conversation = conversation(call) else { return }
        manager.reportConversationEvent(event, for: conversation)
    }

    private func conversation(_ call: UUID) -> Conversation? {
        manager.conversations.first { $0.uuid == call }
    }

    private func send(_ event: SystemCallEvent) {
        if let listener { listener.yield(event) } else { waiting.append(event) }
    }

    private func switched(audio isOn: Bool) {
        isAudioOn = isOn
        send(.audio(isOn: isOn))
    }

    private static func handle(_ call: SystemCall) -> Handle {
        Handle(type: .generic, value: call.link.absoluteString, displayName: call.name)
    }

    private static func update(_ call: SystemCall) -> Conversation.Update {
        Conversation.Update(members: [handle(call)])
    }

    private func take(_ action: ConversationAction) {
        let id = action.conversationUUID
        if own.remove(action.uuid) != nil {
            if action is JoinConversationAction { answered.insert(id) }
            return action.fulfill()
        }
        let asked: SystemCallRequest.Action
        switch action {
        case let start as StartConversationAction: return start.fulfill(dateStarted: Date())
        case is JoinConversationAction:
            answered.insert(id)
            asked = .answer
        case is EndConversationAction:
            answered.remove(id)
            leaving.insert(id)
            asked = .end
        case let mute as MuteConversationAction: asked = .mute(mute.isMuted)
        default: return action.fail()
        }
        let action = Carried(action)
        tellOfArrival(id)
        send(.asked(SystemCallRequest(call: id, action: asked) { isDone in
            await MainActor.run { if isDone { action.value.fulfill() } else { action.value.fail() } }
        }))
    }

    private func tellOfArrival(_ id: UUID) {
        if let call = arriving.removeValue(forKey: id) { send(.reported(call)) }
    }

    /// The system ends an app that lets a push go without reporting its call first.
    private func arrived(_ known: SystemCall?, reported: () -> Void) async {
        let call = known ?? SystemCall(id: UUID(), name: "Potoo", link: URL(filePath: "/"), player: "", until: Date())
        arriving[call.id] = known
        do {
            try await manager.reportNewIncomingConversation(uuid: call.id, update: Self.update(call))
        } catch {
            Self.log.note("phase=reported reason=\(Reason(error).code)")
        }
        reported()
        guard known != nil else { return await end(call.id, as: .failed) }
        tellOfArrival(call.id)
        try? await Task.sleep(for: .seconds(max(0, call.until.timeIntervalSinceNow) + Self.patience))
        if !answered.contains(call.id) { await end(call.id, as: .unanswered) }
    }
}

extension LiveSystemCalls: @preconcurrency PKPushRegistryDelegate {
    public func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {}

    public func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
        guard type == .voIP else { return completion() }
        let call = try? SystemCall(payload: payload.dictionaryPayload)
        let done = Carried(completion)
        Task { await arrived(call) { done.value() } }
    }
}

extension LiveSystemCalls: @preconcurrency ConversationManagerDelegate {
    public func conversationManagerDidBegin(_ manager: ConversationManager) {}

    public func conversationManagerDidReset(_ manager: ConversationManager) {
        answered = []
        own = []
        leaving = []
        isAudioOn = false
        send(.reset)
    }

    public func conversationManager(_ manager: ConversationManager, conversationChanged conversation: Conversation) {}

    public func conversationManager(_ manager: ConversationManager, perform action: ConversationAction) { take(action) }

    public func conversationManager(_ manager: ConversationManager, timedOutPerforming action: ConversationAction) {
        Self.log.problem("phase=timeout")
    }

    public func conversationManager(_ manager: ConversationManager, didActivate audioSession: AVAudioSession) { switched(audio: true) }

    public func conversationManager(_ manager: ConversationManager, didDeactivate audioSession: AVAudioSession) { switched(audio: false) }
}

private struct Carried<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) { self.value = value }
}
#endif
