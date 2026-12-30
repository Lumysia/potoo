import BurrowVoice
import Synchronization

/// The place in the call's sound for the game this device watches.
package final class GameSpeaker: Sendable {
    private let player = Mutex<GameSoundPlayer?>(nil)

    package init() {}

    func play(_ player: GameSoundPlayer?) {
        self.player.withLock { $0 = player }
    }

    /// Interleaved stereo, on the audio thread.
    package func render(into output: UnsafeMutableBufferPointer<Float>) {
        guard let player = player.withLockIfAvailable({ $0 }) ?? nil else { return output.update(repeating: 0) }
        player.render(into: output)
    }
}
