import PotooBurrow
import PotooInterface

/// Turns a game's pictures into video, on a thread of its own.
package protocol PictureEncoder: Sendable {
    /// From now on every encoded picture goes to `take`, with the time its buffer came with.
    func begin(_ take: @escaping @Sendable (SharedPicture, UInt64) -> Void)
    /// Pictures are only taken, and memory for them only held, while it works. It starts at rest.
    func setWorking(_ isWorking: Bool)
    /// Returns at once.
    func encode(_ buffer: GamePictureBuffer, at time: UInt64)
    func setBitrate(_ bitrate: Int, framesPerSecond: Int)
    /// The next picture is a whole one.
    func makeWhole()
    func end()
}
