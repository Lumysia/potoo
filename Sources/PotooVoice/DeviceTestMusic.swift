#if canImport(AVFAudio)
import AudioToolbox
import AVFAudio
import BurrowVoice
import PotooInterface
import Synchronization

/// Plays through an audio unit of its own, the way the engines do.
final class DeviceTestMusic: TestMusic {
    private static let log = Log("voice")

    private let unit = Mutex<TuneUnit?>(nil)

    func play(_ tune: TuneLoop) throws {
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        try unit.withLock { unit in
            let playing = try unit ?? TuneUnit(tune)
            try playing.start()
            unit = playing
        }
    }

    func stop() { unit.withLock { $0 = nil } }

    func giveSessionBack() {
        #if os(iOS)
        Self.log.attempt("give back") { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
    }

    var ports: SoundPorts {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let names = { (ports: [AVAudioSessionPortDescription]) in ports.map(\.portType.rawValue).joined(separator: "+") }
        return SoundPorts(output: names(session.currentRoute.outputs), input: names(session.currentRoute.inputs), volume: Double(session.outputVolume))
        #else
        let route = MacSpeakers().route
        return SoundPorts(output: "\(route)", input: route == .bluetooth ? "built-in" : "default", volume: nil)
        #endif
    }
}

private final class TuneUnit: @unchecked Sendable {
    private let unit: AudioUnit
    private let tune: TuneLoop

    init(_ tune: TuneLoop) throws {
        self.tune = tune
        #if os(iOS)
        let output = kAudioUnitSubType_RemoteIO
        #else
        let output = kAudioUnitSubType_DefaultOutput
        #endif
        var kind = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: output, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &kind) else { throw Reason.unsupported }
        try Self.check(AudioComponentInstanceNew(component, &made), "new")
        guard let made else { throw Reason.unsupported }
        unit = made
        let size = UInt32(MemoryLayout<Float>.size)
        var format = AudioStreamBasicDescription(
            mSampleRate: Double(VoiceFormat.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: size, mFramesPerPacket: 1, mBytesPerFrame: size, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        try Self.check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, UInt32(MemoryLayout.size(ofValue: format))), "format")
        var callback = AURenderCallbackStruct(inputProc: { context, _, _, _, _, buffers in
            guard let buffers else { return noErr }
            let tune = Unmanaged<TuneLoop>.fromOpaque(context).takeUnretainedValue()
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) { tune.fill(UnsafeMutableBufferPointer(buffer)) }
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(tune).toOpaque())
        try Self.check(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout.size(ofValue: callback))), "callback")
        try Self.check(AudioUnitInitialize(unit), "initialize")
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    func start() throws { try Self.check(AudioOutputUnitStart(unit), "start") }

    private static func check(_ status: OSStatus, _ place: String) throws {
        guard status == noErr else { throw Reason.unexpected.with(["sound": "\(place) \(status)"]) }
    }
}
#endif
