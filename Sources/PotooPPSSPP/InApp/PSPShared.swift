import PotooInterface
import Synchronization

/// What friends see and hear of a game while its player shares it. It lives as long as the game does.
final class PSPShared: Sendable {
    private let tap = Mutex<(any GameTap)?>(nil)

    func tap(_ new: (any GameTap)?) { tap.withLock { $0 = new } }

    func picture(_ buffer: GamePictureBuffer, at time: UInt64) { tap.withLock { $0 }?.picture(buffer, at: time) }

    func sound(_ piece: GameSoundPiece) { tap.withLock { $0 }?.sound(piece) }
}
