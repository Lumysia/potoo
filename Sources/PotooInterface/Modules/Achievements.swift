import Foundation

/// One achievement as rules describe it.
public struct AchievementDefinition: Codable, Hashable, Sendable {
    public var id: AchievementID
    public var name: LocalizedText
    public var detail: LocalizedText
    /// Hidden achievements show nothing until unlocked.
    public var hidden: Bool

    public init(id: AchievementID, name: LocalizedText, detail: LocalizedText = "", hidden: Bool = false) {
        self.id = id
        self.name = name
        self.detail = detail
        self.hidden = hidden
    }
}

/// A friends leaderboard as rules define it.
public struct LeaderboardDefinition: Codable, Hashable, Sendable {
    public enum Order: String, Codable, Hashable, Sendable {
        case higherIsBetter
        case lowerIsBetter
    }

    public var id: LeaderboardID
    public var name: LocalizedText
    public var order: Order
    /// How a value reads: `points`, `milliseconds` and so on.
    public var unit: String

    public init(id: LeaderboardID, name: LocalizedText, order: Order, unit: String) {
        self.id = id
        self.name = name
        self.order = order
        self.unit = unit
    }

    public func isBetter(_ value: Int64, than other: Int64) -> Bool {
        order == .higherIsBetter ? value > other : value < other
    }
}

/// A game build's achievement and leaderboard rules, shipped in its `rules` chunk.
public struct AchievementRules: Codable, Hashable, Sendable {
    public var title: TitleID
    public var gameBuild: GameBuildID
    public var version: Int
    /// The registered rule source that evaluates `body`.
    public var source: String
    public var achievements: [AchievementDefinition]
    public var leaderboards: [LeaderboardDefinition]
    public var body: Data

    public init(title: TitleID, gameBuild: GameBuildID, version: Int, source: String, achievements: [AchievementDefinition], leaderboards: [LeaderboardDefinition] = [], body: Data) {
        self.title = title
        self.gameBuild = gameBuild
        self.version = version
        self.source = source
        self.achievements = achievements
        self.leaderboards = leaderboards
        self.body = body
    }
}

/// What rules read from one committed save.
public struct RuleResult: Hashable, Sendable {
    /// Progress per achievement from 0 to 1; 1 unlocks it.
    public var progress: [AchievementID: Double]
    /// The value each leaderboard reads from this save, where it has one.
    public var scores: [LeaderboardID: Int64]

    public init(progress: [AchievementID: Double] = [:], scores: [LeaderboardID: Int64] = [:]) {
        self.progress = progress
        self.scores = scores
    }
}

/// A way to evaluate rules against a committed save. New sources (such as runtime signals)
/// are registered, and rule files name the source they use.
public struct AchievementRuleSource: Registrable {
    public typealias Evaluate = @Sendable (AchievementRules, SaveSnapshot) async throws(Reason) -> RuleResult

    public var name: String
    public var evaluate: Evaluate

    public init(name: String, evaluate: @escaping Evaluate) {
        self.name = name
        self.evaluate = evaluate
    }

    public var key: String { name }
}

public struct AchievementStatus: Hashable, Sendable {
    public var definition: AchievementDefinition
    public var progress: Double
    public var unlocked: Date?

    public init(definition: AchievementDefinition, progress: Double, unlocked: Date?) {
        self.definition = definition
        self.progress = progress
        self.unlocked = unlocked
    }
}

/// One person's best on a leaderboard, ranked on this device.
public struct LeaderboardEntry: Hashable, Sendable {
    public var person: PersonID
    public var rank: Int
    public var score: LeaderboardScore

    public init(person: PersonID, rank: Int, score: LeaderboardScore) {
        self.person = person
        self.rank = rank
        self.score = score
    }
}

public enum AchievementChange: Hashable, Sendable {
    case unlocked(TitleID, AchievementID)
    case newBest(TitleID, LeaderboardID)
    case changed(TitleID)
}

/// Achievements and friends leaderboards from committed saves. Keeps a cursor per game and
/// slot (rules version and save commit), so it resumes after a kill and recomputes kept
/// snapshots when rules change. Writes unlocks, new bests and friend activity.
public protocol Achievements: Sendable {
    func achievements(of title: TitleID) async -> [AchievementStatus]
    /// Evaluates every committed snapshot past the cursors.
    func catchUp() async
    /// Shares an unlock with friends; sharing twice sends one message.
    func share(_ achievement: AchievementID, of title: TitleID) async throws(Reason)
    func leaderboards(of title: TitleID) async -> [LeaderboardDefinition]
    /// The person's and their friends' bests on a board, ranked here. Scores are self-reported.
    func leaderboard(_ board: LeaderboardID, of title: TitleID) async -> [LeaderboardEntry]
    func changes() -> AsyncStream<AchievementChange>
}
