import PotooInterface

/// How large and how often pictures are sent at a bitrate. It steps down at once and up only with
/// room to spare, since every change begins with a whole picture.
struct PicturePace: Hashable {
    private static let steps: [(least: Int, size: GamePictureSize)] = [
        (8_000_000, GamePictureSize(side: 1080, framesPerSecond: 60)),
        (4_000_000, GamePictureSize(side: 720, framesPerSecond: 60)),
        (2_000_000, GamePictureSize(side: 720, framesPerSecond: 30)),
        (0, GamePictureSize(side: 540, framesPerSecond: 30)),
    ]
    private static let spare = 1.25

    private var step: Int

    init(bitrate: Int) {
        step = Self.step(for: bitrate)
    }

    var size: GamePictureSize { Self.steps[step].size }

    mutating func follow(_ bitrate: Int) {
        step = max(step, Self.step(for: bitrate))
        step = min(step, Self.step(for: Int(Double(bitrate) / Self.spare)))
    }

    private static func step(for bitrate: Int) -> Int {
        steps.firstIndex { bitrate >= $0.least } ?? steps.count - 1
    }
}
