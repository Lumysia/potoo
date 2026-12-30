import Testing
@testable import PotooVoice

struct SoundLevelTests {
    private let tune = TestTune.samples(seconds: 2)

    @Test func theTuneIsFoundUnderNoiseAtItsOwnLevel() {
        let recorded = (0..<48_000).map { tune[($0 + 71_000) % tune.count] * 0.1 + Float.random(in: -0.02...0.02) }
        #expect(abs(SoundLevel.echo(of: tune, in: recorded) - (SoundLevel.decibels(tune) - 20)) < 3)
    }

    @Test func noiseHasFarLessOfTheTuneInIt() {
        let noise = (0..<48_000).map { _ in Float.random(in: -0.02...0.02) }
        #expect(SoundLevel.echo(of: tune, in: noise) < SoundLevel.decibels(noise) - 10)
    }

    @Test func aLoopGivesBothChannelsTheSameAndGoesRound() {
        let loop = TuneLoop([1, 2, 3])
        let output = UnsafeMutableBufferPointer<Float>.allocate(capacity: 8)
        defer { output.deallocate() }
        output.initialize(repeating: 9)
        loop.fill(output, stride: 2)
        #expect(Array(output) == Array(repeating: 0, count: 8))
        loop.set(true)
        loop.fill(output, stride: 2)
        #expect(Array(output) == [1, 1, 2, 2, 3, 3, 1, 1])
    }
}
