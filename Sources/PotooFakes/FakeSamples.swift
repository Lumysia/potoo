import Foundation
import PotooInterface

public enum FakeSamples {
    static let builtBy: [EngineID: [DeviceClass]] = ["fake": DeviceClass.allCases]

    public static let lanternValley = HostGame(
        title: "0100f00d00010000",
        name: "Lantern Valley",
        base: FakeDigest.of("lantern-valley base"),
        versions: [
            HostGame.Version(update: nil, number: 0, display: "1.0.0", engines: builtBy),
            HostGame.Version(update: FakeDigest.of("lantern-valley 1.2.0"), number: 131_072, display: "1.2.0", engines: builtBy),
        ],
        dlc: [HostGame.Content(digest: FakeDigest.of("lantern-valley coast"), name: "Coastal Expansion")],
        covers: ["en-US": image(of: coverArt(named: "Lantern Valley"))],
        banner: image(of: bannerArt(named: "Lantern Valley"))
    )

    public static func coverArt(of game: HostGame) -> Data {
        coverArt(named: game.name.resolved(for: ["en"]))
    }

    public static func bannerArt(of game: HostGame) -> Data {
        bannerArt(named: game.name.resolved(for: ["en"]))
    }

    static func image(of data: Data) -> CoverImage {
        CoverImage(digest: FakeDigest.of(data), size: Int64(data.count))
    }

    static func coverArt(named name: String) -> Data {
        art(named: name, width: 64, height: 64)
    }

    static func bannerArt(named name: String) -> Data {
        art(named: name, width: 128, height: 72)
    }

    private static func art(named name: String, width: Int, height: Int) -> Data {
        let seed = name.unicodeScalars.reduce(UInt32(2_166_136_261)) { ($0 ^ $1.value) &* 16_777_619 }
        let tint = (UInt8(truncatingIfNeeded: seed), UInt8(truncatingIfNeeded: seed >> 8), UInt8(truncatingIfNeeded: seed >> 16))
        let side = min(width, height)
        var pixels = Data(capacity: width * height * 3)
        for row in 0..<height {
            for column in 0..<width {
                let dx = column - width / 2, dy = row - height * 3 / 5
                let lit = dx * dx + dy * dy < side * side / 25
                let shade = UInt8(40 + row * 2)
                let (r, g, b): (UInt8, UInt8, UInt8) = lit ? (255, 214, 120) : (tint.0 / 3 &+ shade / 2, tint.1 / 4, tint.2 / 3 &+ shade)
                pixels.append(contentsOf: [b, g, r])
            }
        }
        func little(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        let header = [UInt8(ascii: "B"), UInt8(ascii: "M")] + little(54 + pixels.count, 4) + little(0, 4) + little(54, 4)
            + little(40, 4) + little(width, 4) + little(height, 4) + little(1, 2) + little(24, 2) + little(0, 4) + little(pixels.count, 4)
            + little(2835, 4) + little(2835, 4) + little(0, 4) + little(0, 4)
        return Data(header) + pixels
    }

    public static let harborRacers = HostGame(
        title: "0100f00d00020000",
        name: "Harbor Racers",
        base: FakeDigest.of("harbor-racers base"),
        versions: [HostGame.Version(update: FakeDigest.of("harbor-racers 2.0.1"), number: 196_608, display: "2.0.1", engines: builtBy)]
    )

    public static let memory: [String: Double] = ["fixed+10": 100, "heap+2a0": 100, "heap+2a8": 3, "heap+300": 12.5]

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
    } + GameRecordSettings.definitions

    public static let engine = EngineTraits(engine: "fake", name: "Fake engine", targets: DeviceClass.allCases.map { EngineTarget(device: $0, minimumOS: OSVersion(26)) }, buildsOn: [.macOS, .linux])

    public static func catalog(of games: [HostGame] = [lanternValley, harborRacers], published: Date = Date()) -> HostCatalog {
        HostCatalog(
            games: games,
            engines: [EngineOffer(traits: engine, versions: [EngineVersion(name: "1.0", commit: "0123abcd")], current: "0123abcd")],
            published: published
        )
    }
}
