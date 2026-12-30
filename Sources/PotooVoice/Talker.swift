import BurrowCore
import BurrowVoice
import Synchronization

/// Takes the microphone's sound on its own thread, and sends it while the player isn't muted.
package final class Talker: Sendable {
    private struct State {
        var encoder: Encoding?
        var line: (any VoiceLine)?
    }

    private struct Encoding: @unchecked Sendable {
        let encoder: VoiceEncoder
    }

    private let state = Mutex(State())

    package init() {}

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
        state.withLock { $0.encoder?.encoder.isMuted = isMuted }
    }

    func end() {
        state.withLock { $0 = State() }
    }

    package func hear(_ samples: UnsafeBufferPointer<Float>) {
        state.withLock { state in
            guard let frames = state.encoder?.encoder.add(samples), let line = state.line else { return }
            for frame in frames { line.send(frame) }
        }
    }
}
