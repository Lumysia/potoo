import BurrowCore
import BurrowVoice
import Foundation
import PotooBurrow
import PotooInterface

/// Burrow's calls and the voice of its rooms with this device's microphone and speaker.
public actor LiveVoice: Voice {
    struct Patience: Sendable {
        /// Someone comes into a call this device started.
        var answering: Duration = CallStart.ringing
        /// Everyone's connection broke, and may come back.
        var reconnecting: Duration = .seconds(30)
        /// What a sound test measures its steps with.
        var testClock: any Clock<Duration> = ContinuousClock()
    }

    private struct Current {
        let number: Int
        var call: RunningCall
        var wantsToTalk = false
        var usesMicrophone = false
        var line: (any VoiceLine)?
        var following: Task<Void, Never>?
        var alone: Task<Void, Never>?
        var company = CallCompany()
    }

    /// The voice of a room this device sits in.
    public typealias RoomLines = @Sendable (RoomRef) async throws(Reason) -> any VoiceLine

    static let log = Log("voice")
    private static let listening = Duration.milliseconds(100)

    nonisolated let sound: any CallSound
    let talker: Talker
    let mixer: VoiceMixer
    /// Nil where the sound can't be tested.
    let music: (any TestMusic)?
    private let isSwitchedBySystem: Bool
    private let leaveSound: @Sendable (_ toCall: Bool) async -> Bool
    private let patience: Patience
    private nonisolated let hub = EventHub<RunningCall?>()
    private nonisolated let companyHub = EventHub<CallCompany>()
    private nonisolated let lineHub = EventHub<(any VoiceLine)?>()
    /// Where a game this device watches is heard.
    nonisolated let speaker: GameSpeaker
    private var calls: (any Calls)?
    private var rooms: RoomLines?
    private var me: PeerDevice?
    private var number = 0
    private var current: Current?
    private var switching: Task<Void, Never>?
    private var opening: Task<Result<any VoiceLine, Reason>, Never>?
    private var isAudioOn = false
    private var owesSound = false
    var testing: Task<Recordings, any Error>?

    /// `leaveSound` has the running game leave the audio session to the microphone or take it back.
    package init(sound: any CallSound, talker: Talker, mixer: VoiceMixer, speaker: GameSpeaker, music: (any TestMusic)? = nil, isSwitchedBySystem: Bool, leaveSound: @escaping @Sendable (_ toCall: Bool) async -> Bool) {
        self.init(sound: sound, talker: talker, mixer: mixer, speaker: speaker, music: music, isSwitchedBySystem: isSwitchedBySystem, patience: Patience(), leaveSound: leaveSound)
    }

    init(sound: any CallSound, talker: Talker, mixer: VoiceMixer, speaker: GameSpeaker = GameSpeaker(), music: (any TestMusic)? = nil, isSwitchedBySystem: Bool, patience: Patience, leaveSound: @escaping @Sendable (_ toCall: Bool) async -> Bool) {
        self.sound = sound
        self.talker = talker
        self.mixer = mixer
        self.speaker = speaker
        self.music = music
        self.isSwitchedBySystem = isSwitchedBySystem
        self.patience = patience
        self.leaveSound = leaveSound
    }

    public func connect(_ calls: any Calls, rooms: @escaping RoomLines, as me: PeerDevice) {
        self.calls = calls
        self.rooms = rooms
        self.me = me
    }

    public func disconnect() async {
        await leave()
        calls = nil
        rooms = nil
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

    public nonisolated var company: AsyncStream<CallCompany> {
        let changes = companyHub.subscribe()
        return AsyncStream { continuation in
            let following = Task {
                continuation.yield(await self.current?.company ?? CallCompany())
                for await change in changes { continuation.yield(change) }
                continuation.finish()
            }
            continuation.onTermination = { _ in following.cancel() }
        }
    }

    /// The line of the call from when it is there, and nil once it ends or another call takes its place.
    nonisolated var lines: AsyncStream<(any VoiceLine)?> { lineHub.subscribe() }

    var isInCall: Bool { current != nil }
    var testClock: any Clock<Duration> { patience.testClock }

    // MARK: Coming and going

    public func join(_ place: CallPlace, isMuted: Bool) async {
        if current?.call.place == place {
            if !isMuted { await setMuted(false) }
            return
        }
        number += 1
        let number = number
        await stopTesting()
        guard self.number == number else { return }
        guard current != nil else { return await begin(place, isMuted: isMuted, as: number) }
        let switching = Task { await change(to: place, isMuted: isMuted, as: number) }
        self.switching = switching
        await switching.value
    }

    /// The call before goes on until the new one has taken this device in.
    private func change(to place: CallPlace, isMuted: Bool, as number: Int) async {
        guard self.number == number else { return }
        let line: any VoiceLine
        do throws(Reason) { line = try await open(place) } catch {
            guard self.number == number else { return }
            Self.log.problem("phase=switch reason=\(error.code)")
            hub.send(RunningCall(place: place, phase: .ended(error), isMuted: true))
            hub.send(current?.call)
            return
        }
        guard self.number == number else { return await line.leave() }
        await begin(place, isMuted: isMuted, as: number, on: line)
    }

    private func open(_ place: CallPlace) async throws(Reason) -> any VoiceLine {
        guard let calls, let rooms else { throw .offline }
        switch place {
        case .chat(let scope): return try await open(scope, of: calls)
        case .room(let room): return try await rooms(room)
        }
    }

    /// One call at a time, because Burrow keeps the one it is asked for last.
    private func open(_ scope: Scope, of calls: any Calls) async throws(Reason) -> any VoiceLine {
        let earlier = opening
        let opening = Task { () -> Result<any VoiceLine, Reason> in
            _ = await earlier?.value
            do throws(BurrowError) { return .success(try await calls.join(scope)) } catch { return .failure(error == .full ? .callFull : Reason(burrow: error)) }
        }
        self.opening = opening
        return try await opening.value.get()
    }

    private func begin(_ place: CallPlace, isMuted: Bool, as number: Int, on line: (any VoiceLine)? = nil) async {
        let before = current
        before?.following?.cancel()
        before?.alone?.cancel()
        current = Current(number: number, call: RunningCall(place: place, phase: .connecting, isMuted: true), line: line)
        if before?.line != nil { lineHub.send(nil) }
        companyHub.send(CallCompany())
        let leaving = Task { await before?.line?.leave() }
        do {
            if let before {
                owesSound = true
                if before.usesMicrophone { try sound.apply(.off) }
            }
            guard calls != nil else { throw Reason.offline }
            try applySound()
            do throws(BurrowError) { try talker.begin() } catch { throw Reason(burrow: error) }
            if !isMuted, sound.permission != .undetermined { await openMicrophone(for: number) }
            guard current?.number == number else { return }
            show()
            if !isMuted, sound.permission == .undetermined { Task { await setMuted(false) } }
            current?.following = Task {
                await leaving.value
                await follow(number, in: place, on: line)
            }
            if !isAudioOn { await giveSoundBack() }
        } catch {
            await end(number, Reason(error))
        }
    }

    public func leave() async {
        number += 1
        guard let current else { return }
        await end(current.number, nil)
    }

    private func follow(_ number: Int, in place: CallPlace, on opened: (any VoiceLine)?) async {
        if opened == nil {
            await finishSwitching()
            guard current?.number == number else { return }
        }
        let line: any VoiceLine
        do throws(Reason) { if let opened { line = opened } else { line = try await open(place) } } catch { return await end(number, error) }
        guard let call = current?.call, current?.number == number else { return await line.leave() }
        current?.line = line
        lineHub.send(line)
        line.setMuted(call.isMuted)
        talker.use(line)
        if call.place.room == nil {
            wait(patience.answering, for: number, then: nil)
        } else {
            current?.call.phase = .connected
            current?.company.since = Date()
            show()
        }
        let mixer = mixer
        await withTaskGroup { group in
            group.addTask { for await packet in line.packets { mixer.receive(packet) } }
            group.addTask { for await people in line.people { await self.meet(people, in: number) } }
            let listening = Task { while (try? await Task.sleep(for: Self.listening)) != nil { listen(in: number) } }
            await group.waitForAll()
            listening.cancel()
        }
        await finishSwitching()
        await end(number, line.endedBecause == .full ? .callFull : nil)
    }

    /// Until then it isn’t known whether this call goes on: Burrow ends its line before the new one is here.
    private func finishSwitching() async {
        var waited: Task<Void, Never>?
        while let switching, switching != waited {
            await switching.value
            waited = switching
        }
    }

    private func meet(_ people: [VoicePerson], in number: Int) {
        guard let call = current?.call, current?.number == number else { return }
        change { $0.people = people }
        guard call.place.room == nil, !people.isEmpty else { return }
        let isAlone = people.allSatisfy { $0.peer.person == me?.person }
        switch (call.phase, isAlone) {
        case (.connecting, false):
            current?.alone?.cancel()
            current?.call.phase = .connected
            change { $0.since = $0.since ?? Date() }
            show()
        case (.connected, true):
            current?.call.phase = .connecting
            show()
            wait(patience.reconnecting, for: number, then: .callDropped)
        default: break
        }
    }

    private func listen(in number: Int) {
        guard current?.number == number else { return }
        var talking = mixer.speaking
        if talker.isHeard, let me, current?.company.people.first(where: { $0.peer == me })?.isSilenced != true { talking.insert(me) }
        change { $0.talking = talking }
    }

    private func change(_ body: (inout CallCompany) -> Void) {
        guard let before = current?.company else { return }
        var company = before
        body(&company)
        guard company != before else { return }
        current?.company = company
        companyHub.send(company)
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
        companyHub.send(CallCompany())
        await ended.line?.leave()
        ended.following?.cancel()
        if ended.call.place.room == nil { owesSound = true }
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
        await stopTesting()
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
        let isRoom = current.call.place.room != nil
        try sound.apply(isRoom ? .room(microphone: current.usesMicrophone) : .call(microphone: current.usesMicrophone, isOn: isAudioOn || !isSwitchedBySystem))
    }

    /// The system takes the session away with a call, from a running game as well. A room's voice
    /// and a muted call leave the game its sound unless the microphone was open.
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
