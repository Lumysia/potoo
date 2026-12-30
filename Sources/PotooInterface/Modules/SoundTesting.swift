/// Where a call would be heard.
public enum SoundPlace: String, Codable, CodingKeyRepresentable, Hashable, Sendable, CaseIterable {
    case speaker, headphones
}

public enum SoundTestStep: Hashable, Sendable {
    /// Music plays the way a game does, before the microphone opens.
    case listen
    /// The microphone is open, and the player says nothing.
    case quiet
    case speak
    /// The player hears what the microphone took.
    case hear
    case reckon
}

/// What a sound test measured, in decibels below full scale. An echo is the part of what the
/// microphone took that is the music.
public struct SoundReading: Codable, Hashable, Sendable {
    public enum Music: String, Codable, Hashable, Sendable, CaseIterable {
        case same, quieter, worse
    }

    public enum Speech: String, Codable, Hashable, Sendable, CaseIterable {
        case clear, withMusic, unclear
    }

    public var place: SoundPlace
    /// The system's name for where the music played before the microphone opened, and after.
    public var output = ""
    public var outputWhileTalking = ""
    public var input = ""
    public var volume: Double?
    public var room = 0.0
    public var speech = 0.0
    public var game = 0.0
    public var gameEcho = 0.0
    /// The same for music played the way a watched game is.
    public var watchedGame: Double?
    public var watchedGameEcho: Double?
    /// The same without the system's echo removal, to compare with.
    public var unprocessed: Double?
    public var unprocessedEcho: Double?
    /// What the player heard.
    public var musicAnswer: Music?
    public var speechAnswer: Speech?

    public init(place: SoundPlace) {
        self.place = place
    }
}

/// Tries this device's speaker and microphone out the way a call uses them.
public protocol SoundTesting: Sendable {
    /// Where a call would be heard now, and every change.
    var places: AsyncStream<SoundPlace> { get }
    /// Takes about a minute. Ends with `.cancelled` when a call begins meanwhile.
    func testSound(_ step: @escaping @Sendable (SoundTestStep) -> Void) async throws(Reason) -> SoundReading
}
