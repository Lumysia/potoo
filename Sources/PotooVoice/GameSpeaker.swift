import BurrowVoice
import Synchronization

/// What can stand in the place of a watched game's sound.
package protocol GameSoundSource: Sendable {
    /// Interleaved stereo, on the audio thread.
    func render(into output: UnsafeMutableBufferPointer<Float>)
}

extension GameSoundPlayer: GameSoundSource {}

extension TuneLoop: GameSoundSource {
    package func render(into output: UnsafeMutableBufferPointer<Float>) { fill(output, stride: 2) }
}

/// The place in the call's sound for the game this device watches.
package final class GameSpeaker: Sendable {
    private let player = Mutex<(any GameSoundSource)?>(nil)

    package init() {}

    func play(_ player: (any GameSoundSource)?) {
        self.player.withLock { $0 = player }
    }

    /// Interleaved stereo, on the audio thread.
    package func render(into output: UnsafeMutableBufferPointer<Float>) {
        guard let player = player.withLockIfAvailable({ $0 }) ?? nil else { return output.update(repeating: 0) }
        player.render(into: output)
    }
}
