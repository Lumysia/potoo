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

/// A game build's achievement rules, shipped in its `rules` chunk.
public struct AchievementRules: Codable, Hashable, Sendable {
    public var title: TitleID
    public var gameBuild: GameBuildID
    public var version: Int
    /// The registered rule source that evaluates `body`.
    public var source: String
    public var achievements: [AchievementDefinition]
    public var body: Data

    public init(title: TitleID, gameBuild: GameBuildID, version: Int, source: String, achievements: [AchievementDefinition], body: Data) {
        self.title = title
        self.gameBuild = gameBuild
        self.version = version
        self.source = source
        self.achievements = achievements
        self.body = body
    }
}

/// A way to evaluate rules against a committed save. New sources (such as runtime signals)
/// are registered, and rule files name the source they use.
public struct AchievementRuleSource: Registrable {
    public typealias Evaluate = @Sendable (AchievementRules, SaveSnapshot) async throws(Reason) -> [AchievementID: Double]

    public var name: String
    /// Progress per achievement from 0 to 1; 1 unlocks it.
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

public enum AchievementChange: Hashable, Sendable {
    case unlocked(TitleID, AchievementID)
    case changed(TitleID)
}

/// Achievements from committed saves. Keeps a cursor per game and slot (rules version and save
/// commit), so it resumes after a kill and recomputes kept snapshots when rules change.
public protocol Achievements: Sendable {
    func achievements(of title: TitleID) async -> [AchievementStatus]
    /// Evaluates every committed snapshot past the cursors.
    func catchUp() async
    /// Shares an unlock with friends; sharing twice sends one message.
    func share(_ achievement: AchievementID, of title: TitleID) async throws(Reason)
    func changes() -> AsyncStream<AchievementChange>
}
