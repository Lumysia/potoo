import Foundation
import PotooInterface
import Testing

struct CoverChoiceTests {
    let game = HostGame(title: "0100aaaa00010000", name: "Made-up Game", base: "sha256:01", versions: [], covers: [
        "en-US": CoverImage(digest: "sha256:us", size: 1),
        "en-GB": CoverImage(digest: "sha256:gb", size: 1),
        "ja": CoverImage(digest: "sha256:ja", size: 1),
        "zh-Hans": CoverImage(digest: "sha256:hans", size: 1),
        "zh-Hant": CoverImage(digest: "sha256:hant", size: 1),
    ])

    @Test(arguments: [
        (["zh-Hans-CA", "en-CA"], "sha256:hans"),
        (["zh-Hant-TW"], "sha256:hant"),
        (["en-GB"], "sha256:gb"),
        (["ja-JP", "en-US"], "sha256:ja"),
        (["fr-CA"], "sha256:us"),
    ])
    func aDeviceGetsTheCoverOfItsLanguage(languages: [String], digest: String) {
        #expect(game.cover(for: languages)?.digest == Digest(digest))
    }

    @Test func withoutAmericanEnglishAnyCoverStands() {
        let game = HostGame(title: "0100aaaa00010000", name: "Made-up Game", base: "sha256:01", versions: [], covers: ["ko": CoverImage(digest: "sha256:ko", size: 1)])
        #expect(game.cover(for: ["fr-FR"])?.digest == "sha256:ko")
        #expect(HostGame(title: "0100aaaa00010000", name: "Made-up Game", base: "sha256:01", versions: []).cover(for: ["en"]) == nil)
    }
}
