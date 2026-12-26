import Foundation

/// Which end of a board wins.
public enum ScoreOrder: String, Codable, Hashable, Sendable, CaseIterable {
    case highestFirst
    case lowestFirst
}

/// What a board's scores count.
public enum ScoreUnit: String, Codable, Hashable, Sendable, CaseIterable {
    case number
    case hundredths
    case milliseconds
    case sixtieths

    public func text(_ score: Int64, locale: Locale = .autoupdatingCurrent) -> String {
        let perSecond: Int64
        switch self {
        case .number: return score.formatted(.number.locale(locale))
        case .hundredths: perSecond = 100
        case .milliseconds: perSecond = 1000
        case .sixtieths: perSecond = 60
        }
        let (seconds, rest) = score.quotientAndRemainder(dividingBy: perSecond)
        let time = Duration.seconds(seconds) + .seconds(rest) / Int(perSecond)
        let digits = self == .milliseconds ? 3 : 2
        let pattern: Duration.TimeFormatStyle.Pattern = seconds.magnitude < 3600
            ? .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: digits)
            : .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: digits)
        return time.formatted(.time(pattern: pattern).locale(locale))
    }
}

/// One player's best score on a board.
public struct BoardScore: Hashable, Sendable, Identifiable {
    public var person: PersonRef
    public var value: Int64
    /// Nil when the game keeps no time with the score.
    public var made: Date?
    /// It came together with other boards' and hasn't changed since, so it is what the player's
    /// save already held, most often the value every save starts with.
    public var isFromSave: Bool

    public var id: PersonRef { person }

    public init(person: PersonRef, value: Int64, made: Date? = nil, isFromSave: Bool = false) {
        self.person = person
        self.value = value
        self.made = made
        self.isFromSave = isFromSave
    }
}

/// One of a game's own online boards, with the scores of the person and their friends. Games send
/// no title for a board and no unit for its scores, so `label` holds what the person called it.
public struct ScoreBoard: Hashable, Sendable, Identifiable {
    /// The same on every device and in every room, for one game.
    public var id: String
    /// What the game calls the board: a number, or a short name on newer titles.
    public var gameName: String
    /// Nil when the game doesn't say which end wins; a label may.
    public var gameOrder: ScoreOrder?
    public var label: BoardLabel?
    /// Best first, one per person.
    public var scores: [BoardScore]

    /// A score with its place; equal scores share one.
    public struct Place: Hashable, Sendable {
        public var rank: Int
        public var score: BoardScore
    }

    public var ranked: [Place] {
        scores.reduce(into: []) { places, score in
            let tied = places.last.flatMap { $0.score.value == score.value ? $0.rank : nil }
            places.append(Place(rank: tied ?? places.count + 1, score: score))
        }
    }

    public var order: ScoreOrder { gameOrder ?? label?.order ?? .highestFirst }
    public var unit: ScoreUnit { label?.unit ?? .number }

    /// Someone scored on it since they first went online, or saves disagree, which starting values
    /// don't.
    public var isPlayed: Bool {
        scores.contains { !$0.isFromSave } || Set(scores.map(\.value)).count > 1
    }

    public init(id: String, gameName: String, gameOrder: ScoreOrder? = nil, label: BoardLabel? = nil, scores: [BoardScore]) {
        self.id = id
        self.gameName = gameName
        self.gameOrder = gameOrder
        self.label = label
        self.scores = scores
    }
}

/// What the person's own records of a game come to.
public struct StoredGameRecords: Hashable, Sendable {
    public var count: Int
    public var bytes: Int64
    /// When the newest was stored; nil when none says.
    public var changed: Date?

    public init(count: Int, bytes: Int64, changed: Date?) {
        self.count = count
        self.bytes = bytes
        self.changed = changed
    }
}

/// What games' own online services keep for a player beyond the room: scores, board entries and
/// stored documents. The person's are written by their own devices and shared with friends unless
/// `GameRecordSettings.shareScores` is off; the rooms module gives them to the room server.
public protocol GameRecords: Sendable {
    /// The boards anyone has a score on or a label for, the person and their friends together.
    /// A friend's score counts only under that friend's own account.
    func boards(of title: TitleID) async -> [ScoreBoard]
    /// The person's own records of a game; nil when there are none.
    func stored(of title: TitleID) async -> StoredGameRecords?
    /// Deletes the person's own records of a game from all their devices and from what friends
    /// can read. Friends' records and the person's labels stay.
    func delete(of title: TitleID) async throws(Reason)
    /// Names a board and says which end wins and what its scores count, for the person alone; nil
    /// for all takes the label away.
    func label(_ board: ScoreBoard.ID, of title: TitleID, name: String?, order: ScoreOrder?, unit: ScoreUnit?) async throws(Reason)
    /// The games whose boards or stored records changed.
    func changes() -> AsyncStream<TitleID>
}

/// The settings about scores, each for every game or for one.
public enum GameRecordSettings {
    public static let showScores: SettingID = "app.scores.show"
    public static let shareScores: SettingID = "app.scores.share"

    public static let definitions: [SettingDefinition] = [
        SettingDefinition(
            id: showScores,
            kind: .toggle,
            title: "Show scores",
            summary: "When off, Potoo shows no scores, and boards in the game show only your own.",
            group: "Scores",
            isCommon: true,
            defaultValue: Varying(.bool(true)),
            scope: .globalOrGame,
            layers: [.person],
            effect: .immediately,
            delivery: .module
        ),
        SettingDefinition(
            id: shareScores,
            kind: .toggle,
            title: "Share scores with friends",
            summary: "When off, friends see your scores only in rooms you’re playing in with them.",
            group: "Scores",
            isCommon: true,
            defaultValue: Varying(.bool(true)),
            scope: .globalOrGame,
            layers: [.person],
            effect: .immediately,
            delivery: .module
        ),
    ]
}

extension SettingsStore {
    /// A toggle's value for a game, `fallback` where nothing registers it.
    public func isOn(_ setting: SettingID, for title: TitleID?, otherwise fallback: Bool) async -> Bool {
        guard case .bool(let on)? = await value(of: setting, for: title)?.value else { return fallback }
        return on
    }
}
