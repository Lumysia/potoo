import Foundation

/// Which end of a board wins.
public enum ScoreOrder: String, Codable, Hashable, Sendable, CaseIterable {
    case highestFirst
    case lowestFirst
}

/// One player's best score on a board.
public struct BoardScore: Hashable, Sendable, Identifiable {
    public var person: PersonID
    public var value: Int64
    /// Nil when the game keeps no time with the score.
    public var made: Date?

    public var id: PersonID { person }

    public init(person: PersonID, value: Int64, made: Date? = nil) {
        self.person = person
        self.value = value
        self.made = made
    }
}

/// One of a game's own online boards, with the scores of the person and their friends. Games send
/// no title for a board and no unit for its scores, so `label` holds what a person called it.
public struct ScoreBoard: Hashable, Sendable, Identifiable {
    /// The same on every device and in every room, for one game.
    public var id: String
    /// What the game calls the board: a number, or a short name on newer titles.
    public var gameName: String
    /// Nil when the game doesn't say which end wins; a label may.
    public var gameOrder: ScoreOrder?
    public var label: BoardLabel?
    /// Who set `label`.
    public var labelledBy: PersonID?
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

    public init(id: String, gameName: String, gameOrder: ScoreOrder? = nil, label: BoardLabel? = nil, labelledBy: PersonID? = nil, scores: [BoardScore]) {
        self.id = id
        self.gameName = gameName
        self.gameOrder = gameOrder
        self.label = label
        self.labelledBy = labelledBy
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
    /// can read. Friends' records and labels stay.
    func delete(of title: TitleID) async throws(Reason)
    /// Names a board and says which end wins, for the person and their friends; nil for both
    /// takes the person's own label away.
    func label(_ board: ScoreBoard.ID, of title: TitleID, name: String?, order: ScoreOrder?) async throws(Reason)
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
            title: LocalizedText(["en": "Show scores", "zh-Hans": "显示成绩"]),
            summary: LocalizedText([
                "en": "When off, Potoo shows no scores, and boards in the game show only your own.",
                "zh-Hans": "关闭后，Potoo 不显示任何成绩，游戏里的排行榜也只有你自己的成绩。",
            ]),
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
            title: LocalizedText(["en": "Share scores with friends", "zh-Hans": "与好友分享成绩"]),
            summary: LocalizedText([
                "en": "When off, friends see your scores only in rooms you’re playing in with them.",
                "zh-Hans": "关闭后，只有和你在同一个房间里玩时，好友才能看到你的成绩。",
            ]),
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
