import BurrowCore
import BurrowVoice
import Foundation
import PotooInterface

/// Where a sound test's music comes from: a unit of its own beside the call's sound, as a game has.
package protocol TestMusic: Sendable {
    /// Takes the audio session and plays. Called again after the session was set up anew.
    func play(_ tune: TuneLoop) throws
    func stop()
    /// Lets go of the audio session, so what sounded before the test goes on.
    func giveSessionBack()
    var ports: SoundPorts { get }
}

/// What the system calls the devices in use.
package struct SoundPorts: Hashable, Sendable {
    var output: String
    var input: String
    var volume: Double?

    package init(output: String, input: String, volume: Double?) {
        self.output = output
        self.input = input
        self.volume = volume
    }
}

extension LiveVoice: SoundTesting {
    struct Recordings: Sendable {
        var reading: SoundReading
        var tune: [Float]
        var room: [Float] = []
        var game: [Float] = []
        var speech: [Float] = []
        var watched: [Float]?
        var unprocessed: [Float]?

        var isMissingSound: Bool { [room, game, speech, watched, unprocessed].contains { $0?.isEmpty == true } }

        func reckoned() -> SoundReading {
            var reading = reading
            reading.room = SoundLevel.decibels(room)
            reading.speech = SoundLevel.decibels(speech)
            reading.game = SoundLevel.decibels(game)
            reading.gameEcho = SoundLevel.echo(of: tune, in: game)
            reading.watchedGame = watched.map(SoundLevel.decibels)
            reading.watchedGameEcho = watched.map { SoundLevel.echo(of: tune, in: $0) }
            reading.unprocessed = unprocessed.map(SoundLevel.decibels)
            reading.unprocessedEcho = unprocessed.map { SoundLevel.echo(of: tune, in: $0) }
            return reading
        }
    }

    public nonisolated var places: AsyncStream<SoundPlace> {
        let routes = sound.routes
        return AsyncStream { continuation in
            let following = Task {
                for await route in routes { continuation.yield(SoundPlace(route)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in following.cancel() }
        }
    }

    public func testSound(_ step: @escaping @Sendable (SoundTestStep) -> Void) async throws(Reason) -> SoundReading {
        guard let music else { throw .unsupported }
        guard !isInCall, testing == nil else { throw .busy }
        var isAllowed = sound.permission == .granted
        if !isAllowed { isAllowed = await sound.askForMicrophone() }
        guard isAllowed else { throw .microphoneNotAllowed }
        guard !isInCall, testing == nil else { throw .busy }
        let recording = Task { try await record(music, step) }
        testing = recording
        let result = await withTaskCancellationHandler { await recording.result } onCancel: { recording.cancel() }
        if testing == recording { testing = nil }
        do {
            let recordings = try result.get()
            guard !recordings.isMissingSound else { throw Reason.microphoneSilent }
            step(.reckon)
            return await Task.detached(priority: .userInitiated) { recordings.reckoned() }.value
        } catch {
            throw Reason(error)
        }
    }

    /// A call needs the microphone, so a test gives the sound back first.
    func stopTesting() async {
        guard let testing else { return }
        testing.cancel()
        _ = await testing.result
    }

    private func record(_ music: any TestMusic, _ step: @Sendable (SoundTestStep) -> Void) async throws -> Recordings {
        let place = SoundPlace(sound.route)
        var taken = Recordings(reading: SoundReading(place: place), tune: TestTune.samples())
        let game = TuneLoop(taken.tune), watched = TuneLoop(taken.tune)
        defer {
            speaker.play(nil)
            _ = talker.takeRecording()
            music.stop()
            Self.log.attempt("tested") { try sound.apply(.off) }
            music.giveSessionBack()
        }
        try sound.apply(.off)
        try music.play(game)
        taken.reading.output = music.ports.output
        game.set(true)
        step(.listen)
        try await pause(5)

        try sound.apply(.room(microphone: true))
        try music.play(game)
        try await pause(2)
        let ports = music.ports
        taken.reading.outputWhileTalking = ports.output
        taken.reading.input = ports.input
        taken.reading.volume = ports.volume

        step(.quiet)
        taken.game = try await listen(6)
        game.set(false)
        try await pause(1)
        taken.room = try await listen(2)
        if place == .speaker {
            speaker.play(watched)
            watched.set(true)
            try await pause(1)
            taken.watched = try await listen(6)
            speaker.play(nil)
        }
        game.set(true)
        try await pause(1)

        step(.speak)
        taken.speech = try await listen(8)
        game.set(false)
        step(.hear)
        try await playBack(taken.speech)

        if place == .speaker {
            step(.quiet)
            try sound.apply(.off)
            try sound.apply(.unprocessed)
            try music.play(game)
            game.set(true)
            try await pause(2)
            taken.unprocessed = try await listen(6)
        }
        return taken
    }

    private func pause(_ seconds: Double) async throws { try await testClock.sleep(for: .seconds(seconds)) }

    private func listen(_ seconds: Double) async throws -> [Float] {
        talker.startRecording()
        try await pause(seconds)
        return talker.takeRecording()
    }

    private func playBack(_ samples: [Float]) async throws {
        let speaker = try JSONDecoder().decode(PeerDevice.self, from: JSONEncoder().encode(Self.standIn))
        let frames = try samples.withUnsafeBufferPointer { try VoiceEncoder().add($0) }
        try await play(frames, from: speaker, by: testClock)
        try await pause(0.5)
    }

    private func play(_ frames: [VoiceFrame], from speaker: PeerDevice, by clock: some Clock<Duration>) async throws {
        var next = clock.now
        for frame in frames {
            mixer.receive(VoicePacket(from: speaker, frame: frame))
            next = next.advanced(by: .milliseconds(20))
            try await clock.sleep(until: next, tolerance: nil)
        }
    }

    private static let standIn = ["person": Data(repeating: 7, count: 32), "device": Data(repeating: 7, count: 32)]
}

extension SoundPlace {
    init(_ route: SoundRoute) { self = route == .speaker ? .speaker : .headphones }
}
