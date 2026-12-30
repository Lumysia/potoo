#if canImport(CoreVideo)
import CoreVideo

public typealias GamePictureBuffer = CVPixelBuffer
#else
public typealias GamePictureBuffer = AnyObject
#endif

/// Takes what a running game shows and plays, for others to watch. Times are the device's uptime
/// in nanoseconds.
public protocol GameTap: AnyObject, Sendable {
    /// One picture, on a thread of the engine's that must not be kept waiting. The engine has few
    /// buffers and leaves pictures out while all of them are held.
    func picture(_ buffer: GamePictureBuffer, at time: UInt64)
    /// What one of the game's sound outputs plays next or has just played, on the audio thread:
    /// copy it and return.
    func sound(_ piece: GameSoundPiece)
    /// Nothing more comes, though nobody here asked for that: the player stopped it in the
    /// system's menu bar, or the game's window is gone.
    func ended()
}

public struct GameSoundPiece {
    /// Which output plays it; a game may play through several at once.
    public var output: Int
    /// Interleaved samples, valid only during the call.
    public var samples: UnsafePointer<Int16>
    public var frames: Int
    public var channels: Int
    public var rate: Int
    public var time: UInt64

    public init(output: Int, samples: UnsafePointer<Int16>, frames: Int, channels: Int, rate: Int, time: UInt64) {
        self.output = output
        self.samples = samples
        self.frames = frames
        self.channels = channels
        self.rate = rate
        self.time = time
    }
}

/// How large and how often the engine hands over pictures. Every one costs the GPU another
/// drawing, so ask for no more than is sent.
public struct GamePictureSize: Hashable, Sendable {
    /// The most the shorter side may have.
    public var side: Int
    public var framesPerSecond: Int

    public init(side: Int, framesPerSecond: Int) {
        self.side = side
        self.framesPerSecond = framesPerSecond
    }
}
