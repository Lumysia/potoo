import Foundation
import PotooInterface

/// Made-up games, settings and rules for tests and previews.
public enum FakeSamples {
    public static let lanternValley = HostGame(
        title: "0100f00d00010000",
        name: "Lantern Valley",
        base: FakeDigest.of("lantern-valley base"),
        versions: [
            HostGame.Version(update: nil, label: "1.0.0"),
            HostGame.Version(update: FakeDigest.of("lantern-valley 1.2.0"), label: "1.2.0"),
        ],
        dlc: [HostGame.Content(digest: FakeDigest.of("lantern-valley coast"), name: "Coastal Expansion")],
        cover: FakeDigest.of("Lantern Valley cover")
    )

    public static func coverArt(of game: HostGame) -> Data {
        Data("\(game.name) cover".utf8)
    }

    public static let harborRacers = HostGame(
        title: "0100f00d00020000",
        name: "Harbor Racers",
        base: FakeDigest.of("harbor-racers base"),
        versions: [HostGame.Version(update: FakeDigest.of("harbor-racers 2.0.1"), label: "2.0.1")]
    )

    public static let engineSettings: [SettingDefinition] = [
        SettingDefinition(
            id: "engine.fake.frame-rate",
            kind: .choice([SettingOption(value: .int(30), title: "30 fps"), SettingOption(value: .int(60), title: "60 fps")]),
            title: "Frame rate",
            group: "Display",
            isCommon: true,
            defaultValue: Varying(.int(30), exceptions: [.mac: .int(60)]),
            delivery: .engine
        ),
        SettingDefinition(
            id: "engine.fake.render-scale",
            kind: .range(lower: 0.5, upper: 2, step: 0.25),
            title: "Render scale",
            group: "Display",
            defaultValue: Varying(.double(1)),
            delivery: .engine
        ),
    ]

    public static let appSettings: [SettingDefinition] = [
        SettingDefinition(
            id: "app.saves.always-ask",
            kind: .toggle,
            title: "Always ask which save to use",
            group: "Saves",
            defaultValue: Varying(.bool(false)),
            scope: .global,
            effect: .immediately,
            delivery: .module
        ),
    ] + [ActivityKind.startedPlaying, .unlockedAchievement, .finishedGame].map { kind in
        SettingDefinition(id: kind.setting, kind: .toggle, title: LocalizedText(["en": "Show friends: \(kind.rawValue)"]), group: "Friends", defaultValue: Varying(.bool(true)), scope: .global, effect: .immediately, delivery: .module)
    }

    public static func catalog(published: Date = Date()) -> HostCatalog {
        HostCatalog(
            games: [lanternValley, harborRacers],
            engine: "fake",
            engineCommit: "0123abcd",
            targets: [BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), BuildTarget(platform: .macOS, minimumOS: OSVersion(26))],
            published: published
        )
    }

    /// The rule source fakes use: an achievement unlocks when its keyword appears in the save,
    /// and a leaderboard reads the number after `<board>=` in it.
    public static let keywordRules = AchievementRuleSource(name: "fake.keywords") { (rules, snapshot) throws(Reason) in
        let keywords = try Wire.decode([AchievementID: String].self, from: rules.body)
        let save = String(decoding: (try? Data(contentsOf: snapshot.location.appendingPathComponent("save"))) ?? Data(), as: UTF8.self)
        var scores: [LeaderboardID: Int64] = [:]
        for board in rules.leaderboards {
            let words = save.split(whereSeparator: \.isWhitespace)
            if let word = words.first(where: { $0.hasPrefix("\(board.id)=") }), let value = Int64(word.dropFirst(board.id.rawValue.count + 1)) {
                scores[board.id] = value
            }
        }
        return RuleResult(progress: keywords.mapValues { save.contains($0) ? 1 : 0 }, scores: scores)
    }

    public static func lanternValleyRules() throws(Reason) -> AchievementRules {
        AchievementRules(
            title: lanternValley.title,
            gameBuild: "any",
            version: 1,
            source: keywordRules.name,
            achievements: [
                AchievementDefinition(id: "first-harvest", name: "First Harvest", detail: "Bring in a crop."),
                AchievementDefinition(id: "lighthouse", name: "Keeper of the Light", hidden: true),
            ],
            leaderboards: [LeaderboardDefinition(id: "biggest-fish", name: "Biggest Fish", order: .higherIsBetter, unit: "grams")],
            body: try Wire.encode(["first-harvest": "harvest", "lighthouse": "lighthouse"] as [AchievementID: String])
        )
    }
}
