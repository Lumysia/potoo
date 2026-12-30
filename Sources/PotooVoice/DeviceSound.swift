#if canImport(AVFAudio)
import AVFAudio
import BurrowVoice
import PotooInterface

/// The call's side of the audio session, and the engine that plays the voices and hears the player.
/// The system switches the session on for a call, and a game for itself; for a room's voice it is
/// switched on here. It is never switched off here, because a game may be sounding.
final class DeviceSound: CallSound, @unchecked Sendable {
    private static let log = Log("voice")
    private static let gameFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(VoiceFormat.sampleRate), channels: 2, interleaved: true)!

    private let queue = DispatchQueue(label: "app.potoo.voice", qos: .userInitiated)
    private let voices: VoiceMixer
    private let games: GameSpeaker
    private let heard: @Sendable (UnsafeBufferPointer<Float>) -> Void
    private var state = SoundState.off
    private var listening: AVAudioEngine?
    private var talking: AVAudioEngine?
    private var isProcessed = false
    private var microphone: UInt32?
    private var isInterrupted = false
    private var watching: [any NSObjectProtocol] = []
    private let routeHub = EventHub<SoundRoute>(keepingNewest: 1)

    init(voices: VoiceMixer, games: GameSpeaker, heard: @escaping @Sendable (UnsafeBufferPointer<Float>) -> Void) {
        self.voices = voices
        self.games = games
        self.heard = heard
        watch(.AVAudioEngineConfigurationChange) { sound, _ in sound.refresh() }
        #if os(iOS)
        watch(AVAudioSession.routeChangeNotification) { sound, _ in sound.refresh() }
        watch(AVAudioSession.interruptionNotification) { sound, kind in
            guard let kind, !sound.state.isSwitchedBySystem else { return }
            if kind == .began { sound.pause() } else { sound.resume() }
        }
        watch(AVAudioSession.mediaServicesWereResetNotification) { sound, _ in
            sound.isInterrupted = false
            sound.dropEngines()
            sound.refresh()
        }
        #else
        speakers.watch(on: queue) { [weak self] in self?.refresh() }
        #endif
    }

    deinit {
        for one in watching { NotificationCenter.default.removeObserver(one) }
    }

    var permission: MicrophonePermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        default: .undetermined
        }
    }

    func askForMicrophone() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    var route: SoundRoute { queue.sync { currentRoute } }

    var routes: AsyncStream<SoundRoute> {
        let changes = routeHub.subscribe()
        queue.async { self.routeHub.send(self.currentRoute) }
        return changes
    }

    func apply(_ state: SoundState) throws(Reason) {
        let result = queue.sync { () -> Result<Void, any Error> in
            if state != self.state { isInterrupted = false }
            self.state = state
            return Result { try settle() }
        }
        do { try result.get() } catch { throw Reason(error) }
    }

    private func watch(_ name: Notification.Name, _ react: @escaping @Sendable (DeviceSound, Interruption?) -> Void) {
        watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
            guard let self else { return }
            let interruption = Interruption(notification)
            queue.async { react(self, interruption) }
        })
    }

    /// Something else sounds, a call from the phone for one, and the session is not to be taken back before it is over.
    private func pause() {
        isInterrupted = true
        listening?.stop()
        talking?.stop()
    }

    private func resume() {
        isInterrupted = false
        refresh()
    }

    private func refresh() {
        routeHub.send(currentRoute)
        guard state != .off, !isInterrupted else { return }
        Self.log.attempt("route") { try settle() }
    }

    private func settle() throws {
        guard let (microphone, isOn) = state.parts else {
            dropEngines()
            try setUpSession(for: nil)
            return
        }
        let route = currentRoute
        let plan: MicrophonePlan? = state == .unprocessed ? .unprocessed : microphone ? MicrophonePlan(route: route, wasProcessed: isProcessed) : nil
        try setUpSession(for: plan)
        #if os(iOS)
        if !state.isSwitchedBySystem { try AVAudioSession.sharedInstance().setActive(true) }
        #endif
        if let plan { choose(plan.isProcessed ? nil : ownMicrophone(for: route)) }
        let listens = plan == nil || self.microphone != nil
        if !isOn || !listens { listening?.stop() }
        if !isOn || plan == nil { talking?.stop() }
        guard isOn else { return }
        if listens { try listen() }
        if let plan { try talk(plan) }
    }

    /// One engine has one device for both directions, so a microphone of its own needs a second one.
    private func choose(_ microphone: UInt32?) {
        guard microphone != self.microphone else { return }
        talking?.stop()
        talking = nil
        self.microphone = microphone
    }

    private func dropEngines() {
        listening?.stop()
        talking?.stop()
        listening = nil
        talking = nil
        isProcessed = false
        microphone = nil
    }

    private func listen() throws {
        let engine = listening ?? speaking(AVAudioEngine())
        listening = engine
        guard !engine.isRunning else { return }
        engine.prepare()
        try engine.start()
    }

    private func talk(_ plan: MicrophonePlan) throws {
        let isNew = talking == nil
        let engine = talking ?? AVAudioEngine()
        let mustProcess = plan.isProcessed && (isNew || !isProcessed)
        guard isNew || mustProcess || !engine.isRunning else { return }
        engine.stop()
        talking = nil
        let input = engine.inputNode
        if mustProcess {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        #if os(macOS)
        if let microphone { try input.auAudioUnit.setDeviceID(microphone) }
        #endif
        if isNew, microphone == nil { _ = speaking(engine) }
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        let hearing = try Hearing(format, heard: heard)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format) { buffer, _ in hearing.take(buffer) }
        engine.prepare()
        try engine.start()
        talking = engine
        isProcessed = plan.isProcessed
    }

    private func speaking(_ engine: AVAudioEngine) -> AVAudioEngine {
        let voices = voices
        let source = AVAudioSourceNode(format: Hearing.format) { _, _, count, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                guard let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                voices.render(into: UnsafeMutableBufferPointer(start: samples, count: Int(count)))
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: Hearing.format)
        let games = games
        let game = AVAudioSourceNode(format: Self.gameFormat) { _, _, _, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                games.render(into: UnsafeMutableBufferPointer(buffer))
            }
            return noErr
        }
        engine.attach(game)
        engine.connect(game, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: Double(VoiceFormat.sampleRate), channels: 2))
        return engine
    }

    #if os(iOS)
    private var currentRoute: SoundRoute {
        switch AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: .bluetooth
        case .headphones, .usbAudio: .wired
        default: .speaker
        }
    }

    private func ownMicrophone(for route: SoundRoute) -> UInt32? { nil }

    private func setUpSession(for plan: MicrophonePlan?) throws {
        let session = AVAudioSession.sharedInstance()
        guard let plan else {
            guard session.category != .playback || session.mode != .default else { return }
            return try session.setCategory(.playback, mode: .default)
        }
        let mode: AVAudioSession.Mode = plan.isVoiceChat ? .voiceChat : .default
        let options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
        guard session.category != .playAndRecord || session.mode != mode || !session.categoryOptions.isSuperset(of: options) else { return }
        try session.setCategory(.playAndRecord, mode: mode, options: options)
    }
    #else
    private let speakers = MacSpeakers()

    private var currentRoute: SoundRoute { speakers.route }

    private func ownMicrophone(for route: SoundRoute) -> UInt32? { route == .bluetooth ? MacSpeakers.builtInMicrophone : nil }

    private func setUpSession(for plan: MicrophonePlan?) throws {}
    #endif
}

private enum Interruption {
    case began
    case ended

    init?(_ notification: Notification) {
        #if os(iOS)
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
        self = kind == .began ? .began : .ended
        #else
        return nil
        #endif
    }
}

/// Turns what the microphone gives into the one format the encoder takes.
private final class Hearing: @unchecked Sendable {
    static let format = AVAudioFormat(standardFormatWithSampleRate: Double(VoiceFormat.sampleRate), channels: 1)!

    private let converter: AVAudioConverter
    private let ratio: Double
    private let heard: @Sendable (UnsafeBufferPointer<Float>) -> Void

    init(_ format: AVAudioFormat, heard: @escaping @Sendable (UnsafeBufferPointer<Float>) -> Void) throws {
        guard format.sampleRate > 0, format.channelCount > 0, let converter = AVAudioConverter(from: format, to: Self.format) else {
            throw Reason.unsupported.with(["microphone": "\(format.sampleRate)/\(format.channelCount)"])
        }
        converter.channelMap = [0]
        converter.primeMethod = .none
        self.converter = converter
        self.heard = heard
        ratio = Self.format.sampleRate / format.sampleRate
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32) else { return }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
        _ = converter.convert(to: output, error: nil) { _, status in
            defer { next = nil }
            status.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        guard output.frameLength > 0, let samples = output.floatChannelData?[0] else { return }
        heard(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }
}

extension Permission {
    public static let microphone = Permission(
        "Microphone", title: "Microphone", purpose: "Talk in calls, and in games that listen", symbol: "microphone",
        settings: .macPrivacy("Privacy_Microphone"),
        state: {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: .allowed
            case .undetermined: .notAsked
            default: .denied
            }
        },
        request: { _ = await AVAudioApplication.requestRecordPermission() }
    )
}

extension LiveVoice {
    /// `isSwitchedBySystem` says whether the system's call screen switches the audio session on.
    public init(isSwitchedBySystem: Bool, leaveSound: @escaping @Sendable (_ toCall: Bool) async -> Bool) {
        let talker = Talker()
        let mixer = VoiceMixer()
        let speaker = GameSpeaker()
        self.init(sound: DeviceSound(voices: mixer, games: speaker) { talker.hear($0) }, talker: talker, mixer: mixer, speaker: speaker, music: DeviceTestMusic(), isSwitchedBySystem: isSwitchedBySystem, leaveSound: leaveSound)
    }
}
#endif
