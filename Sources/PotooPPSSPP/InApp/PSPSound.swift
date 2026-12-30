#if os(iOS)
import AVFAudio
import PotooInterface

@MainActor final class PSPSound {
    private nonisolated static let rate = 48000.0
    private nonisolated static let longest = 8192

    private let output = AVAudioEngine()
    private var changes: NSObjectProtocol?
    private var isPaused = false

    init(_ engine: PPSSPPLibrary, shared: PSPShared) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2) else { return }
        let source = Self.source(engine, shared, format)
        output.attach(source)
        output.connect(source, to: output.mainMixerNode, format: format)
    }

    private nonisolated static func source(_ engine: PPSSPPLibrary, _ shared: PSPShared, _ format: AVAudioFormat) -> AVAudioSourceNode {
        let mixed = Mixed(longest * 2)
        return AVAudioSourceNode(format: format) { _, now, frames, buffers in
            let channels = UnsafeMutableAudioBufferListPointer(buffers), count = min(Int(frames), longest)
            engine.fill(mixed.samples, frames: count, rate: rate)
            let time = UInt64(AVAudioTime.seconds(forHostTime: now.pointee.mHostTime) * 1e9)
            shared.sound(GameSoundPiece(output: 0, samples: mixed.samples, frames: count, channels: 2, rate: Int(rate), time: time))
            for (channel, buffer) in channels.enumerated() {
                guard let to = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<count { to[frame] = Float(mixed.samples[frame * 2 + min(channel, 1)]) / 32768 }
                for frame in count..<max(count, Int(frames)) { to[frame] = 0 }
            }
            return noErr
        }
    }

    func start() {
        changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: output, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.run() }
        }
        run()
    }

    func pause(_ paused: Bool) {
        isPaused = paused
        if paused { output.pause() } else { run() }
    }

    func restart() {
        output.pause()
        run()
    }

    func stop() {
        changes.map(NotificationCenter.default.removeObserver)
        changes = nil
        output.stop()
    }

    private func run() {
        guard changes != nil, !isPaused, !output.isRunning else { return }
        do {
            try output.start()
        } catch {
            Log("ppsspp").problem("sound=off error=\((error as NSError).code)")
        }
    }
}

private final class Mixed: @unchecked Sendable {
    let samples: UnsafeMutablePointer<Int16>

    init(_ count: Int) {
        samples = .allocate(capacity: count)
        samples.initialize(repeating: 0, count: count)
    }

    deinit { samples.deallocate() }
}
#endif
