import BurrowVoice
import PotooInterface
import Synchronization

/// Lays what a game's outputs play over one another, by the time each sample is heard. The audio
/// thread writes without waiting, one thread reads.
final class GameSoundMix: Sendable {
    static let channels = SoundLine.channels
    private static let outputs = 4
    /// Reading stays at least this far behind the clock, so an output that is a little late still
    /// counts, and further behind when what is heard arrives later than that.
    private static let leastLag = SoundLine.rate / 50
    private static let mostLag = SoundLine.rate / 5

    private let lines = (0..<outputs).map { _ in SoundLine() }
    private let position = Mutex<Int?>(nil)
    private let lag = Atomic<Int>(leastLag)
    /// The most that was needed since the lag was last looked at, so that one late moment isn't
    /// paid for until the end.
    private let needed = Atomic<Int>(leastLag)
    private let looked = Mutex<Int?>(nil)
    private static let memory = SoundLine.rate * 10

    func write(_ piece: GameSoundPiece, at now: UInt64) {
        guard piece.rate > 0 else { return }
        let heard = SoundLine.frame(at: piece.time) + piece.frames * SoundLine.rate / piece.rate
        let wanted = min(Self.mostLag, SoundLine.frame(at: now) - heard + Self.leastLag)
        needed.max(wanted, ordering: .relaxed)
        lag.max(wanted, ordering: .relaxed)
        lines.first { $0.belongs(to: piece.output) }?.write(piece)
    }

    /// What was heard since the last time, and the time of its first sample.
    func read(at now: UInt64, _ take: (UnsafeBufferPointer<Float>, UInt64) -> Void) {
        shorten(at: SoundLine.frame(at: now))
        let end = max(0, SoundLine.frame(at: now) - lag.load(ordering: .relaxed))
        let start = position.withLock { position in
            defer { position = max(end, position ?? end) }
            return max(position ?? end, end - SoundLine.capacity / 2)
        }
        guard end > start else { return }
        var mixed = [Float](repeating: 0, count: (end - start) * Self.channels)
        mixed.withUnsafeMutableBufferPointer { mixed in
            for line in lines { line.mix(into: mixed, from: start) }
            for index in mixed.indices { mixed[index] = min(1, max(-1, mixed[index])) }
            take(UnsafeBufferPointer(mixed), SoundLine.time(of: start))
        }
    }

    private func shorten(at frame: Int) {
        let isDue = looked.withLock { looked in
            guard let last = looked, frame - last < Self.memory else {
                defer { looked = frame }
                return looked != nil
            }
            return false
        }
        if isDue { lag.store(needed.exchange(Self.leastLag, ordering: .relaxed), ordering: .relaxed) }
    }
}

/// The last moments of one output in stereo at 48 kHz.
private final class SoundLine: @unchecked Sendable {
    static let rate = VoiceFormat.sampleRate
    static let channels = 2
    static let capacity = 1 << 15
    private static let slack = rate / 100

    private let output = Atomic<Int>(-1)
    private let written = Atomic<Int>(0)
    private let samples: UnsafeMutablePointer<Float>
    private var phase = 0.0
    private var last: (left: Float, right: Float) = (0, 0)

    init() {
        samples = .allocate(capacity: Self.capacity * Self.channels)
        samples.initialize(repeating: 0, count: Self.capacity * Self.channels)
    }

    deinit { samples.deallocate() }

    static func frame(at time: UInt64) -> Int { Int(time / 1_000 * UInt64(rate / 1_000) / 1_000) }
    static func time(of frame: Int) -> UInt64 { UInt64(frame) * 1_000 / UInt64(rate / 1_000) * 1_000 }

    func belongs(to output: Int) -> Bool {
        let (isFree, owner) = self.output.compareExchange(expected: -1, desired: output, ordering: .relaxed)
        return isFree || owner == output
    }

    func write(_ piece: GameSoundPiece) {
        guard piece.frames > 0, piece.channels > 0 else { return }
        let start = Self.frame(at: piece.time)
        var end = written.load(ordering: .relaxed)
        if start > end + Self.slack {
            for frame in max(end, start - Self.capacity)..<start { put(0, 0, at: frame) }
            end = start
            phase = 0
        } else if start < end - Self.slack {
            return
        }
        let step = Double(piece.rate) / Double(Self.rate)
        while phase < Double(piece.frames) - 1 {
            let index = Int(phase.rounded(.down))
            let part = Float(phase - Double(index))
            let from = index < 0 ? last : Self.frame(index, of: piece)
            let to = part > 0 ? Self.frame(index + 1, of: piece) : from
            put(from.left + (to.left - from.left) * part, from.right + (to.right - from.right) * part, at: end)
            end += 1
            phase += step
        }
        phase -= Double(piece.frames)
        last = Self.frame(piece.frames - 1, of: piece)
        written.store(end, ordering: .releasing)
    }

    func mix(into output: UnsafeMutableBufferPointer<Float>, from start: Int) {
        let end = written.load(ordering: .acquiring)
        let first = max(start, end - Self.capacity / 2 - output.count / Self.channels)
        let last = min(end, start + output.count / Self.channels)
        guard first < last else { return }
        for frame in first..<last {
            let from = (frame & (Self.capacity - 1)) * Self.channels, to = (frame - start) * Self.channels
            output[to] += samples[from]
            output[to + 1] += samples[from + 1]
        }
    }

    private func put(_ left: Float, _ right: Float, at frame: Int) {
        let index = (frame & (Self.capacity - 1)) * Self.channels
        samples[index] = left
        samples[index + 1] = right
    }

    private static func frame(_ index: Int, of piece: GameSoundPiece) -> (left: Float, right: Float) {
        let at = piece.samples + index * piece.channels
        func sample(_ channel: Int) -> Float { Float(at[channel]) / 32_768 }
        switch piece.channels {
        case 1: return (sample(0), sample(0))
        case 6...:
            let centre = sample(2) * 0.707
            return (sample(0) + centre + sample(4) * 0.707, sample(1) + centre + sample(5) * 0.707)
        default: return (sample(0), sample(1))
        }
    }
}
