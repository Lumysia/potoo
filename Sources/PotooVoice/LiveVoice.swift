import BurrowCore
import BurrowVoice
import PotooBurrow
import PotooInterface

/// Burrow's calls with this device's microphone and speaker.
public actor LiveVoice: Voice {
    struct Patience: Sendable {
        /// Someone comes into a call this device started.
        var answering: Duration = CallStart.ringing
        /// Everyone's connection broke, and may come back.
        var reconnecting: Duration = .seconds(30)
    }

    private struct Current {
        let number: Int
        var call: RunningCall
        var wantsToTalk = false
        var usesMicrophone = false
        var line: (any VoiceLine)?
        var following: Task<Void, Never>?
        var alone: Task<Void, Never>?
    }

    private static let log = Log("voice")

    private let sound: any CallSound
    private let talker: Talker
    private let mixer: VoiceMixer
    private let isSwitchedBySystem: Bool
    private let leaveSound: @Sendable (_ toCall: Bool) async -> Bool
    private let patience: Patience
    private nonisolated let hub = EventHub<RunningCall?>()
    private nonisolated let lineHub = EventHub<(any VoiceLine)?>()
    /// Where a game this device watches is heard.
    nonisolated let speaker: GameSpeaker
    private var calls: (any Calls)?
    private var me: PersonID?
    private var number = 0
    private var current: Current?
    private var isAudioOn = false
    private var owesSound = false

    /// `leaveSound` has the running game leave the audio session to the microphone or take it back.
    package init(sound: any CallSound, talker: Talker, mixer: VoiceMixer, speaker: GameSpeaker, isSwitchedBySystem: Bool, leaveSound: @escaping @Sendable (_ toCall: Bool) async -> Bool) {
        self.init(sound: sound, talker: talker, mixer: mixer, speaker: speaker, isSwitchedBySystem: isSwitchedBySystem, patience: Patience(), leaveSound: leaveSound)
    }

    init(sound: any CallSound, talker: Talker, mixer: VoiceMixer, speaker: GameSpeaker = GameSpeaker(), isSwitchedBySystem: Bool, patience: Patience, leaveSound: @escaping @Sendable (_ toCall: Bool) async -> Bool) {
        self.sound = sound
        self.talker = talker
        self.mixer = mixer
        self.speaker = speaker
        self.isSwitchedBySystem = isSwitchedBySystem
        self.patience = patience
        self.leaveSound = leaveSound
    }

    public func connect(_ calls: any Calls, as me: PersonID) {
        self.calls = calls
        self.me = me
    }

    public func disconnect() async {
        await leave()
        calls = nil
    }

    public nonisolated var running: AsyncStream<RunningCall?> {
        let changes = hub.subscribe()
        return AsyncStream { continuation in
            let following = Task {
                continuation.yield(await self.current?.call)
                for await change in changes { continuation.yield(change) }
                continuation.finish()
            }
            continuation.onTermination = { _ in following.cancel() }
        }
    }

    /// The line of the call from when it is there, and nil once it ends or another call takes its place.
    nonisolated var lines: AsyncStream<(any VoiceLine)?> { lineHub.subscribe() }

    // MARK: Coming and going

    public func join(_ scope: Scope, isMuted: Bool) async {
        if current?.call.scope == scope {
            if !isMuted { await setMuted(false) }
            return
        }
        number += 1
        let number = number
        let before = current
        before?.following?.cancel()
        before?.alone?.cancel()
        current = Current(number: number, call: RunningCall(scope: scope, phase: .connecting, isMuted: true))
        if before?.line != nil { lineHub.send(nil) }
        let leaving = Task { await before?.line?.leave() }
        do {
            if let before {
                owesSound = true
                if before.usesMicrophone { try sound.apply(.off) }
            }
            guard let calls else { throw Reason.offline }
            try applySound()
            do throws(BurrowError) { try talker.begin() } catch { throw Reason(burrow: error) }
            if !isMuted, sound.permission != .undetermined { await openMicrophone(for: number) }
            guard current?.number == number else { return }
            show()
            if !isMuted, sound.permission == .undetermined { Task { await setMuted(false) } }
            current?.following = Task {
                await leaving.value
                await follow(calls, in: scope, number)
            }
            if !isAudioOn { await giveSoundBack() }
        } catch {
            await end(number, Reason(error))
        }
    }

    public func leave() async {
        guard let current else { return }
        await end(current.number, nil)
    }

    private func follow(_ calls: any Calls, in scope: Scope, _ number: Int) async {
        let line: any VoiceLine
        do throws(BurrowError) {
            line = try await calls.join(scope)
        } catch {
            return await end(number, Reason(burrow: error))
        }
        guard let call = current?.call, current?.number == number else { return await line.leave() }
        current?.line = line
        lineHub.send(line)
        line.setMuted(call.isMuted)
        talker.use(line)
        wait(patience.answering, for: number, then: nil)
        let mixer = mixer
        await withTaskGroup { group in
            group.addTask { for await packet in line.packets { mixer.receive(packet) } }
            group.addTask { for await people in line.people { await self.meet(people, in: number) } }
        }
        await end(number, nil)
    }

    private func meet(_ people: [VoicePerson], in number: Int) {
        guard let call = current?.call, current?.number == number, !people.isEmpty else { return }
        let isAlone = people.allSatisfy { $0.peer.person == me }
        switch (call.phase, isAlone) {
        case (.connecting, false):
            current?.alone?.cancel()
            current?.call.phase = .connected
            show()
        case (.connected, true):
            current?.call.phase = .connecting
            show()
            wait(patience.reconnecting, for: number, then: .callDropped)
        default: break
        }
    }

    private func wait(_ time: Duration, for number: Int, then reason: Reason?) {
        current?.alone?.cancel()
        current?.alone = Task {
            guard (try? await Task.sleep(for: time)) != nil else { return }
            await end(number, reason)
        }
    }

    private func end(_ number: Int, _ reason: Reason?) async {
        guard let ended = current, ended.number == number else { return }
        current = nil
        ended.alone?.cancel()
        talker.end()
        Self.log.attempt("quiet") { try sound.apply(.off) }
        var call = ended.call
        call.phase = .ended(reason)
        if let reason { Self.log.problem("phase=ended reason=\(reason.code)") }
        if ended.line != nil { lineHub.send(nil) }
        hub.send(call)
        hub.send(nil)
        await ended.line?.leave()
        ended.following?.cancel()
        owesSound = true
        await giveSoundBack()
    }

    private func show() {
        guard let current else { return }
        hub.send(current.call)
    }

    // MARK: The microphone

    public func setMuted(_ isMuted: Bool) async {
        guard let number = current?.number else { return }
        if isMuted { mute(because: nil) } else { await openMicrophone(for: number) }
        show()
    }

    private func mute(because reason: Reason?) {
        guard current != nil else { return }
        current?.wantsToTalk = false
        current?.call.isMuted = true
        current?.call.mutedBecause = reason
        talker.setMuted(true)
        current?.line?.setMuted(true)
    }

    private func openMicrophone(for number: Int) async {
        guard current?.number == number, current?.call.isMuted == true else { return }
        current?.wantsToTalk = true
        do {
            var isAllowed = sound.permission == .granted
            if !isAllowed { isAllowed = await sound.askForMicrophone() }
            guard isAllowed else { throw Reason.microphoneNotAllowed }
            guard isWaiting(number) else { return }
            guard await leaveSound(true) else { throw Reason.engineTooOldForCalls }
            owesSound = true
            guard isWaiting(number) else { return await giveSoundBack() }
            current?.usesMicrophone = true
            try applySound()
            current?.call.isMuted = false
            current?.call.mutedBecause = nil
            talker.setMuted(false)
            current?.line?.setMuted(false)
        } catch {
            guard isWaiting(number) else { return }
            let reason = Reason(error)
            Self.log.problem("phase=microphone reason=\(reason.code)")
            current?.usesMicrophone = false
            Self.log.attempt("listen") { try applySound() }
            mute(because: reason)
            await giveSoundBack()
        }
    }

    private func isWaiting(_ number: Int) -> Bool { current?.number == number && current?.wantsToTalk == true }

    /// A game sets the audio session up for itself while it starts, over what the call had.
    public func gameStarted() async {
        guard let current, current.usesMicrophone else { return }
        let isLeft = await leaveSound(true)
        guard self.current?.number == current.number else { return }
        self.current?.usesMicrophone = isLeft
        Self.log.attempt("game") { try applySound() }
        guard !isLeft, self.current?.call.isMuted == false else { return }
        mute(because: .engineTooOldForCalls)
        show()
    }

    // MARK: The audio session

    public func audioActivated() async {
        isAudioOn = true
        Self.log.attempt("activated") { try applySound() }
    }

    public func audioDeactivated() async {
        isAudioOn = false
        Self.log.attempt("deactivated") { try applySound() }
        await giveSoundBack()
    }

    private func applySound() throws(Reason) {
        guard let current else { return try sound.apply(.off) }
        try sound.apply(.call(microphone: current.usesMicrophone, isOn: isAudioOn || !isSwitchedBySystem))
    }

    /// The system takes the session away with the call, from a running game as well. A muted call
    /// that never opened the microphone leaves the game its sound.
    private func giveSoundBack() async {
        if let current {
            guard !current.usesMicrophone, !current.wantsToTalk else { return }
        } else {
            guard !isAudioOn else { return }
        }
        guard owesSound else { return }
        owesSound = false
        _ = await leaveSound(false)
    }
}
