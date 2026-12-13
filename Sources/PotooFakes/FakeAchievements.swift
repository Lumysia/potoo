import Foundation
import PotooInterface

/// Achievements and leaderboards on one device: rules from the installed build's `rules` chunk,
/// results from committed snapshots past a cursor, unlocks and new bests as grow-only records,
/// friend activity when its setting allows, shares sent once.
public actor FakeAchievements: Achievements {
    private struct Cursor: Equatable {
        var rules: Int
        var commit: Int
    }

    private let world: FakeWorld
    private let person: PersonID
    private let saves: any Saves
    private let installer: any Installer
    private let settings: any SettingsStore
    private let sources: Registry<AchievementRuleSource>
    private var cursors: [String: Cursor] = [:]
    private var progress: [TitleID: [AchievementID: Double]] = [:]
    private var shared: Set<String> = []
    private let hub = EventHub<AchievementChange>()

    public init(world: FakeWorld, person: PersonID, saves: any Saves, installer: any Installer, settings: any SettingsStore, sources: Registry<AchievementRuleSource>) {
        self.world = world
        self.person = person
        self.saves = saves
        self.installer = installer
        self.settings = settings
        self.sources = sources
    }

    /// Catches up whenever a save is committed.
    public func follow() {
        let changes = saves.changes()
        Task { [weak self] in
            for await change in changes {
                guard let self else { return }
                if case .committed = change { await catchUp() }
            }
        }
    }

    public func achievements(of title: TitleID) async -> [AchievementStatus] {
        guard let rules = await rules(of: title) else { return [] }
        let unlocks = await world.records(AchievementUnlock.self, of: person).filter { $0.title == title }
        return rules.achievements.map { definition in
            let unlock = unlocks.first { $0.achievement == definition.id }
            return AchievementStatus(definition: definition, progress: unlock == nil ? progress[title]?[definition.id] ?? 0 : 1, unlocked: unlock?.unlocked)
        }
    }

    public func catchUp() async {
        for state in await installer.states() {
            guard let rules = await rules(of: state.title), let source = sources[rules.source] else { continue }
            let key = "\(state.title)/\(UserSlot.primary.rawValue)"
            let cursor = cursors[key]
            let rerun = cursor?.rules != rules.version
            for snapshot in await saves.snapshots(of: state.title, slot: .primary) where rerun || snapshot.commit > (cursor?.commit ?? 0) {
                guard let result = try? await source.evaluate(rules, snapshot) else { continue }
                await absorb(result, rules: rules, snapshot: snapshot)
                cursors[key] = Cursor(rules: rules.version, commit: snapshot.commit)
            }
        }
    }

    public func share(_ achievement: AchievementID, of title: TitleID) async throws(Reason) {
        guard let unlock = await world.records(AchievementUnlock.self, of: person).first(where: { $0.title == title && $0.achievement == achievement }) else { throw .notUnlocked }
        guard shared.insert(unlock.recordKey).inserted else { return }
        let name = await rules(of: title)?.achievements.first { $0.id == achievement }?.name ?? LocalizedText(["en": achievement.rawValue])
        try await world.send(AchievementShare(title: title, gameName: await gameName(of: title), achievement: achievement, name: name, unlocked: unlock.unlocked), from: person, to: Array(await world.friends(of: person)))
    }

    public func leaderboards(of title: TitleID) async -> [LeaderboardDefinition] {
        await rules(of: title)?.leaderboards ?? []
    }

    public func leaderboard(_ board: LeaderboardID, of title: TitleID) async -> [LeaderboardEntry] {
        guard let definition = await leaderboards(of: title).first(where: { $0.id == board }) else { return [] }
        var bests: [(PersonID, LeaderboardScore)] = []
        for someone in [person] + (await world.friends(of: person)).sorted() {
            let scores = await world.records(LeaderboardScore.self, of: someone).filter { $0.title == title && $0.board == board }
            if let best = scores.reduce(nil, { best, score in best.map { definition.isBetter(score.value, than: $0.value) ? score : $0 } ?? score }) {
                bests.append((someone, best))
            }
        }
        bests.sort { definition.isBetter($0.1.value, than: $1.1.value) }
        return bests.enumerated().map { LeaderboardEntry(person: $0.element.0, rank: $0.offset + 1, score: $0.element.1) }
    }

    public nonisolated func changes() -> AsyncStream<AchievementChange> {
        hub.subscribe()
    }

    private func absorb(_ result: RuleResult, rules: AchievementRules, snapshot: SaveSnapshot) async {
        let title = snapshot.title
        let unlocked = Set(await world.records(AchievementUnlock.self, of: person).filter { $0.title == title }.map(\.achievement))
        for (id, value) in result.progress.sorted(by: { $0.key < $1.key }) {
            progress[title, default: [:]][id] = max(progress[title]?[id] ?? 0, value)
            guard value >= 1, !unlocked.contains(id) else { continue }
            try? await world.write(AchievementUnlock(title: title, achievement: id, unlocked: snapshot.taken, gameBuild: snapshot.gameBuild), for: person)
            if await settings.value(of: ActivityKind.unlockedAchievement.setting, for: nil)?.value != .bool(false) {
                try? await world.write(FriendActivity(id: "unlock/\(title)/\(id)", kind: .unlockedAchievement, title: title, gameName: await gameName(of: title), at: snapshot.taken, details: ["achievement": id.rawValue]), for: person)
            }
            hub.send(.unlocked(title, id))
        }
        let own = await world.records(LeaderboardScore.self, of: person).filter { $0.title == title }
        for definition in rules.leaderboards {
            guard let value = result.scores[definition.id] else { continue }
            let best = own.filter { $0.board == definition.id }.map(\.value)
            guard best.allSatisfy({ definition.isBetter(value, than: $0) }) else { continue }
            let id = ScoreID("\(title)/\(definition.id)/\(snapshot.slot.rawValue)/\(snapshot.commit)")
            try? await world.write(LeaderboardScore(id: id, title: title, board: definition.id, gameBuild: snapshot.gameBuild, value: value, achieved: snapshot.taken, commit: snapshot.commit, clean: snapshot.clean), for: person)
            hub.send(.newBest(title, definition.id))
        }
        hub.send(.changed(title))
    }

    private func gameName(of title: TitleID) async -> String {
        await world.records(LibraryEntry.self, of: person).first { $0.title == title }?.name ?? title.rawValue
    }

    private func rules(of title: TitleID) async -> AchievementRules? {
        guard let build = await installer.state(of: title).current,
              let chunk = build.artifact.chunks.first(where: { $0.role == .rules }),
              let url = build.files[chunk.digest],
              let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return try? Wire.decode(AchievementRules.self, from: data)
    }
}
