import BurrowCore
import BurrowVoice
import Synchronization

/// Takes the microphone's sound on its own thread, and sends it while the player isn't muted.
package final class Talker: Sendable {
    private struct State {
        var encoder: Encoding?
        var line: (any VoiceLine)?
        var recording: [Float]?
        var spoke: ContinuousClock.Instant?
    }

    private struct Encoding: @unchecked Sendable {
        let encoder: VoiceEncoder
    }

    private let state = Mutex(State())

    /// The loudness a voice has at least, as those who listen take it.
    private static let audible: UInt8 = 77
    private static let lasting = Duration.milliseconds(300)

    package init() {}

    /// Whether the others hear the player now.
    var isHeard: Bool {
        state.withLock { $0.spoke.map { .now - $0 < Self.lasting } ?? false }
    }

    func begin() throws(BurrowError) {
        let encoder = try VoiceEncoder()
        encoder.isMuted = true
        let encoding = Encoding(encoder: encoder)
        state.withLock { $0 = State(encoder: encoding) }
    }

    func use(_ line: any VoiceLine) {
        state.withLock { $0.line = line }
    }

    func setMuted(_ isMuted: Bool) {
        state.withLock { state in
            state.encoder?.encoder.isMuted = isMuted
            if isMuted { state.spoke = nil }
        }
    }

    func end() {
        state.withLock { $0 = State() }
    }

    /// Keeps what the microphone hears until it is taken.
    func startRecording() {
        state.withLock { $0.recording = [] }
    }

    func takeRecording() -> [Float] {
        state.withLock { state in
            defer { state.recording = nil }
            return state.recording ?? []
        }
    }

    package func hear(_ samples: UnsafeBufferPointer<Float>) {
        state.withLock { state in
            state.recording?.append(contentsOf: samples)
            guard let frames = state.encoder?.encoder.add(samples), let line = state.line else { return }
            for frame in frames { line.send(frame) }
            if frames.contains(where: { $0.loudness >= Self.audible }) { state.spoke = .now }
        }
    }
}
