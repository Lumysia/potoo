import Foundation
import PotooInterface

/// Made-up games and settings for tests and previews.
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
        covers: ["en-US": CoverImage(digest: FakeDigest.of("Lantern Valley cover"), size: 20)]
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
    ] + [ActivityKind.startedPlaying, .finishedGame].map { kind in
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
}
