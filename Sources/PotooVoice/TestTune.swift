import BurrowVoice
import Foundation
import Synchronization

/// Music like a game's, made up here, whose echo can be found again in a recording.
enum TestTune {
    private static let level: Float = 0.35
    private static let notes: [Float] = [261.63, 329.63, 392, 523.25, 440, 349.23, 293.66, 392]

    static func samples(seconds: Int = 4) -> [Float] {
        let rate = VoiceFormat.sampleRate
        let beat = rate / 4
        var noise: UInt64 = 0x9E37_79B9_7F4A_7C15
        return (0..<seconds * rate).map { index in
            let (step, inside) = (index / beat, Float(index % beat) / Float(rate))
            let note = notes[(step * 5 + step / 8) % notes.count]
            let time = Float(index % rate) / Float(rate)
            let tone = (1...4).reduce(Float(0)) { sum, part in
                let turns = (note * Float(part) * time).truncatingRemainder(dividingBy: 1)
                return sum + sin(2 * .pi * turns) / Float(part * 2)
            }
            noise ^= noise << 13
            noise ^= noise >> 7
            noise ^= noise << 17
            let hit = step.isMultiple(of: 2) ? Float(noise % 2000) / 1000 - 1 : 0
            return level * (0.6 * tone * exp(-5 * inside) + 0.5 * hit * exp(-40 * inside))
        }
    }
}

/// Plays samples over and over while it is on, on an audio thread.
package final class TuneLoop: Sendable {
    private let samples: [Float]
    private let isOn = Atomic(false)
    private let place = Atomic(0)

    init(_ samples: [Float]) {
        self.samples = samples
    }

    func set(_ on: Bool) { isOn.store(on, ordering: .relaxed) }

    /// `stride` is the number of interleaved channels, which all get the same.
    func fill(_ output: UnsafeMutableBufferPointer<Float>, stride: Int = 1) {
        guard isOn.load(ordering: .relaxed), !samples.isEmpty else { return output.update(repeating: 0) }
        var next = place.load(ordering: .relaxed)
        for index in output.indices {
            output[index] = samples[next]
            if index % stride == stride - 1 { next = next + 1 == samples.count ? 0 : next + 1 }
        }
        place.store(next, ordering: .relaxed)
    }
}

enum SoundLevel {
    static let silence = -120.0

    static func decibels(_ samples: some Collection<Float>) -> Double {
        guard !samples.isEmpty else { return silence }
        return decibels(power: samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
    }

    /// How loud `tune` is inside `recorded`, wherever in the tune the recording starts.
    static func echo(of tune: [Float], in recorded: [Float]) -> Double {
        let step = 6
        let (tune, recorded) = (thin(tune, by: step), thin(recorded, by: step))
        let window = VoiceFormat.sampleRate / step / 2
        guard tune.count > window, recorded.count >= window else { return silence }
        let powers = stride(from: 0, through: recorded.count - window, by: window).map { start in
            strongest(of: tune, in: recorded[start..<start + window]) / Double(window)
        }
        return decibels(power: powers.reduce(0, +) / Double(powers.count))
    }

    private static func strongest(of tune: [Float], in piece: ArraySlice<Float>) -> Double {
        guard piece.contains(where: { abs($0) > 1e-6 }) else { return 0 }
        var best = 0.0
        for shift in tune.indices {
            var (product, power) = (0.0, 0.0)
            var place = shift
            for sample in piece {
                let other = Double(tune[place])
                product += Double(sample) * other
                power += other * other
                place = place + 1 == tune.count ? 0 : place + 1
            }
            if power > 1e-9 { best = max(best, product * product / power) }
        }
        return best
    }

    private static func thin(_ samples: [Float], by step: Int) -> [Float] {
        stride(from: 0, to: samples.count - step + 1, by: step).map { start in samples[start..<start + step].reduce(0, +) / Float(step) }
    }

    private static func decibels(power: Double) -> Double { power > 1e-12 ? 10 * log10(power) : silence }
}
