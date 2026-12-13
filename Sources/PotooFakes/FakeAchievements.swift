import Foundation
import PotooInterface

/// Achievements on one device: rules from the installed build's `rules` chunk, progress from
/// committed snapshots past a cursor, unlocks as grow-only records, shares sent once.
public actor FakeAchievements: Achievements {
    private struct Cursor: Equatable {
        var rules: Int
        var commit: Int
    }

    private let world: FakeWorld
    private let person: PersonID
    private let saves: any Saves
    private let installer: any Installer
    private let sources: Registry<AchievementRuleSource>
    private var cursors: [String: Cursor] = [:]
    private var progress: [TitleID: [AchievementID: Double]] = [:]
    private var shared: Set<String> = []
    private let hub = EventHub<AchievementChange>()

    public init(world: FakeWorld, person: PersonID, saves: any Saves, installer: any Installer, sources: Registry<AchievementRuleSource>) {
        self.world = world
        self.person = person
        self.saves = saves
        self.installer = installer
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
            for slot in [UserSlot.primary] {
                let key = "\(state.title)/\(slot.rawValue)"
                let cursor = cursors[key]
                let rerun = cursor?.rules != rules.version
                for snapshot in await saves.snapshots(of: state.title, slot: slot) where rerun || snapshot.commit > (cursor?.commit ?? 0) {
                    guard let values = try? await source.evaluate(rules, snapshot) else { continue }
                    await absorb(values, of: state.title, build: snapshot.gameBuild, at: snapshot.taken)
                    cursors[key] = Cursor(rules: rules.version, commit: snapshot.commit)
                }
            }
        }
    }

    public func share(_ achievement: AchievementID, of title: TitleID) async throws(Reason) {
        guard let unlock = await world.records(AchievementUnlock.self, of: person).first(where: { $0.title == title && $0.achievement == achievement }) else { throw Reason("not-unlocked") }
        guard shared.insert(unlock.recordKey).inserted else { return }
        let name = await rules(of: title)?.achievements.first { $0.id == achievement }?.name ?? LocalizedText(["en": achievement.rawValue])
        let game = await world.records(LibraryEntry.self, of: person).first { $0.title == title }?.name ?? title.rawValue
        try await world.send(AchievementShare(title: title, gameName: game, achievement: achievement, name: name, unlocked: unlock.unlocked), from: person, to: Array(await world.friends(of: person)))
    }

    public nonisolated func changes() -> AsyncStream<AchievementChange> {
        hub.subscribe()
    }

    private func absorb(_ values: [AchievementID: Double], of title: TitleID, build: GameBuildID, at date: Date) async {
        let unlocked = Set(await world.records(AchievementUnlock.self, of: person).filter { $0.title == title }.map(\.achievement))
        for (id, value) in values.sorted(by: { $0.key < $1.key }) {
            progress[title, default: [:]][id] = max(progress[title]?[id] ?? 0, value)
            guard value >= 1, !unlocked.contains(id) else { continue }
            try? await world.write(AchievementUnlock(title: title, achievement: id, unlocked: date, gameBuild: build), for: person)
            hub.send(.unlocked(title, id))
        }
        hub.send(.changed(title))
    }

    private func rules(of title: TitleID) async -> AchievementRules? {
        guard let build = await installer.state(of: title).current,
              let chunk = build.artifact.chunks.first(where: { $0.role == .rules }),
              let url = build.files[chunk.digest],
              let data = FileManager.default.contents(atPath: url.path) else { return nil }
        return try? Wire.decode(AchievementRules.self, from: data)
    }
}
