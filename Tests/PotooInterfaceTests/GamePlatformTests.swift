import Foundation
import PotooInterface
import Testing

@Suite struct GamePlatformTests {
    private let kite = GamePlatform(id: "kite", name: "Kite") { $0.count == 9 && $0.allSatisfy(\.isLetter) }
    private let digits = GamePlatform.unprefixed(id: "digits", name: "Digits") { $0.count == 4 && $0.allSatisfy(\.isNumber) }

    @Test func aTitleCarriesItsPlatform() throws {
        let title = try #require(kite.title("lanternic"))
        #expect(title == "KITE-LANTERNIC")
        #expect(kite.has(title) && !digits.has(title))
        #expect(digits.title("0042") == "0042" && !kite.has("0042"))
        #expect(try JSONDecoder().decode([TitleID].self, from: JSONEncoder().encode([title])) == [title])
    }

    @Test func whatAPlatformDoesNotKnowIsNotItsGame() {
        #expect(kite.title("lantern") == nil)
        #expect(!kite.has("KITE-") && !kite.has("OTHER-LANTERNIC") && !digits.has("OTHER-0042"))
        #expect(GamePlatform(id: "kite", name: "Kite").title("../lantern") == nil)
    }

    @Test func aBareCodeNeverLooksLikeAnotherPlatformsTitle() {
        #expect(!GamePlatform.unprefixed(id: "any", name: "Any", isCode: { _ in true }).has("KITE-LANTERN"))
    }

    @Test func anIdThatCouldBlurIntoATitleIsRefused() async {
        await #expect(processExitsWith: .failure) { _ = GamePlatform(id: "kite-box", name: "Kite Box") }
        await #expect(processExitsWith: .failure) { _ = GamePlatform(id: "Kite", name: "Kite") }
    }

    @Test func aTitleFitsASaveFile() {
        let open = GamePlatform(id: "kite", name: "Kite")
        #expect(open.title(String(repeating: "A", count: 18))?.rawValue.utf8.count == GamePlatform.longestTitle)
        #expect(open.title(String(repeating: "A", count: 19)) == nil)
    }
}
