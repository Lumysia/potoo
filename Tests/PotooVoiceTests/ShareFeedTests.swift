import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface
import Testing
@testable import PotooVoice

struct ShareFeedTests {
    @Test func aWholePictureCarriesWhatADecoderNeedsAndTheNextOnesFollowIt() throws {
        let whole = SharedPicture(codec: .hevc, parameterSets: [Data([1, 2]), Data(repeating: 7, count: 300)], isWhole: true, bytes: Data([9, 9]))
        let next = SharedPicture(codec: .hevc, parameterSets: whole.parameterSets, isWhole: false, bytes: Data([5]))
        let first = GamePicture(time: 0, isWhole: true, bytes: PictureBytes.pack(whole))
        let second = GamePicture(time: 16, isWhole: false, bytes: PictureBytes.pack(next))
        #expect(PictureBytes.unpack(first, after: nil) == whole)
        #expect(PictureBytes.unpack(second, after: whole) == next)
        #expect(PictureBytes.unpack(second, after: nil) == nil)
        for length in 0..<304 { #expect(PictureBytes.unpack(GamePicture(time: 0, isWhole: true, bytes: first.bytes.prefix(length)), after: nil) == nil) }
    }

    @Test func aControllersStateSurvivesTheWay() {
        let pad = PadState(buttons: [.bottom, .menu, .dpadDown], leftStick: .init(x: .min, y: 1), rightStick: .init(x: -300, y: .max))
        #expect(PadBytes.unpack(PadBytes.pack(pad)) == pad)
        #expect(pad.leftStick.x == -PadState.Stick.most)
        for length in [0, 9, 11] { #expect(PadBytes.unpack(Data(repeating: 1, count: length)) == nil) }
    }

    @Test func aLongNameIsCutToWhatFits() throws {
        let bytes = ShareDetails(title: "0100000000010000", name: String(repeating: "ゲーム", count: 200)).bytes
        #expect(bytes.count <= Limits.shareDetailsBytes)
        let details = try JSONDecoder().decode(ShareDetails.self, from: bytes)
        #expect(details.title == "0100000000010000")
        #expect(details.name.count > 100)
    }

    @Test func thePaceStepsDownAtOnceAndUpWithRoomToSpare() {
        var pace = PicturePace(bitrate: 8_000_000)
        #expect(pace.size == GamePictureSize(side: 1080, framesPerSecond: 60))
        pace.follow(7_900_000)
        #expect(pace.size == GamePictureSize(side: 720, framesPerSecond: 60))
        pace.follow(8_500_000)
        #expect(pace.size == GamePictureSize(side: 720, framesPerSecond: 60))
        pace.follow(10_000_000)
        #expect(pace.size == GamePictureSize(side: 1080, framesPerSecond: 60))
        pace.follow(1_000_000)
        #expect(pace.size == GamePictureSize(side: 540, framesPerSecond: 30))
    }

    @Test func outputsAreMixedByTheTimeTheyAreHeard() {
        let mix = GameSoundMix()
        let start: UInt64 = 1_000_000_000
        #expect(read(mix, at: start).isEmpty)
        write(mix, output: 3, level: 8_192, frames: 480, at: start)
        write(mix, output: 7, level: 4_096, frames: 480, at: start + 5_000_000)
        let heard = read(mix, at: start + 40_000_000)
        #expect(heard.count == 2 * 48 * 40)
        let lag = 960
        #expect(abs(heard[2 * (lag + 100)] - 0.25) < 0.01)
        #expect(abs(heard[2 * (lag + 300)] - 0.375) < 0.01)
        #expect(abs(heard[2 * (lag + 600)] - 0.125) < 0.01)
        #expect(heard[2 * (lag + 800)] == 0)
    }

    @Test func soundThatArrivesAfterItWasPlayedIsStillSentWhole() {
        let mix = GameSoundMix()
        let start: UInt64 = 1_000_000_000
        var heard: [Float] = []
        for piece in 0..<50 {
            let time = start + UInt64(piece) * 10_000_000
            write(mix, output: 0, level: 8_192, frames: 480, at: time, arriving: time + 60_000_000)
            heard += read(mix, at: time + 60_000_000)
        }
        let first = heard.firstIndex { $0 != 0 } ?? heard.count
        #expect(heard.count - first > 2 * 480 * 40)
        #expect(heard[first...].allSatisfy { abs($0 - 0.25) < 0.01 })
    }

    @Test func oneLateMomentIsNotPaidForUntilTheEnd() {
        let mix = GameSoundMix()
        let start: UInt64 = 1_000_000_000
        write(mix, output: 0, level: 8_192, frames: 480, at: start, arriving: start + 150_000_000)
        var heard: [Float] = []
        for piece in 16..<2_600 {
            let time = start + UInt64(piece) * 10_000_000
            write(mix, output: 0, level: 8_192, frames: 480, at: time)
            heard = read(mix, at: time + 10_000_000)
        }
        write(mix, output: 0, level: 16_384, frames: 480, at: start + 26_000_000_000)
        heard = read(mix, at: start + 26_030_000_000)
        #expect(abs(heard[heard.count - 20] - 0.5) < 0.01)
    }

    @Test func aClockThatJustBeganIsNoTrouble() {
        let mix = GameSoundMix()
        write(mix, output: 0, level: 8_192, frames: 480, at: 0)
        #expect(read(mix, at: 0).isEmpty)
        #expect(read(mix, at: 10_000_000).isEmpty)
        #expect(read(mix, at: 30_000_000).prefix(2 * 470).allSatisfy { abs($0 - 0.25) < 0.01 })
    }

    @Test func anotherRateKeepsItsPitchAcrossPieces() {
        let mix = GameSoundMix()
        let start: UInt64 = 1_000_000_000
        _ = read(mix, at: start)
        let tone = (0..<3_200).map { Int16(sin(Double($0) * 2 * .pi * 440 / 32_000) * 16_000) }
        for piece in 0..<10 {
            tone[(piece * 320)..<((piece + 1) * 320)].withUnsafeBufferPointer {
                mix.write(GameSoundPiece(output: 0, samples: $0.baseAddress!, frames: 320, channels: 1, rate: 32_000, time: start + UInt64(piece) * 10_000_000), at: start)
            }
        }
        let heard = read(mix, at: start + 120_000_000)
        let played = stride(from: 2 * 960, to: 2 * (960 + 4_700), by: 2).map { heard[$0] }
        for index in 1..<played.count { #expect(abs(played[index] - played[index - 1]) < 0.04) }
        let crossings = zip(played, played.dropFirst()).count { $0 < 0 && $1 >= 0 }
        #expect((42...44).contains(crossings))
    }

    private func write(_ mix: GameSoundMix, output: Int, level: Int16, frames: Int, at time: UInt64, arriving now: UInt64? = nil) {
        [Int16](repeating: level, count: frames * 2).withUnsafeBufferPointer {
            mix.write(GameSoundPiece(output: output, samples: $0.baseAddress!, frames: frames, channels: 2, rate: 48_000, time: time), at: now ?? time)
        }
    }

    private func read(_ mix: GameSoundMix, at time: UInt64) -> [Float] {
        var heard: [Float] = []
        mix.read(at: time) { samples, _ in heard = Array(samples) }
        return heard
    }
}
