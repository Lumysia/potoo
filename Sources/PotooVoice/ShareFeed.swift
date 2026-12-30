import BurrowCore
import BurrowVoice
import Dispatch
import PotooBurrow
import PotooInterface

/// The way of a game's picture and sound from the engine into the call.
final class ShareFeed: GameTap {
    private static let log = Log("sharing")
    private static let soundPause = Duration.milliseconds(20)

    let encoder: any PictureEncoder
    private let mix = GameSoundMix()
    private let line: any ShareLine
    private let start: UInt64
    private let now: @Sendable () -> UInt64
    private let whenEnded: @Sendable () -> Void

    init(_ line: any ShareLine, encoder: any PictureEncoder, whenEnded: @escaping @Sendable () -> Void = {}, now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.line = line
        self.encoder = encoder
        self.now = now
        self.whenEnded = whenEnded
        start = now()
        encoder.begin { [line, start] picture, time in
            line.send(GamePicture(time: Self.milliseconds(time, since: start), isWhole: picture.isWhole, bytes: PictureBytes.pack(picture)))
        }
    }

    func picture(_ buffer: GamePictureBuffer, at time: UInt64) {
        encoder.encode(buffer, at: time)
    }

    func sound(_ piece: GameSoundPiece) {
        mix.write(piece, at: now())
    }

    func ended() {
        whenEnded()
    }

    /// Sends what the game plays until it is cancelled.
    func sendSound() async {
        let encoder: GameSoundEncoder
        do throws(BurrowError) { encoder = try GameSoundEncoder() } catch {
            return Self.log.problem("phase=sound reason=\(Reason(burrow: error).code)")
        }
        while !Task.isCancelled {
            mix.read(at: now()) { samples, time in
                for sound in encoder.add(samples, at: Self.milliseconds(time, since: start)) { line.send(sound) }
            }
            try? await Task.sleep(for: Self.soundPause)
        }
    }

    private static func milliseconds(_ time: UInt64, since start: UInt64) -> UInt32 {
        UInt32(truncatingIfNeeded: (time > start ? time - start : 0) / 1_000_000)
    }
}
