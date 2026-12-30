import PotooInterface
import PotooPSP
import Testing

struct PSPPlatformTests {
    @Test(arguments: [
        ("PSP-ULUS10041", true), ("PSP-HB0123456789AB", true),
        ("ULUS10041", false), ("PSP-ULUS1004", false), ("PSP-ULUS1004X", false), ("PSP-HB0123", false), ("PSP-", false), ("0100000000010000", false),
    ]) func onlyItsOwnTitlesAreItsGames(title: TitleID, isItsOwn: Bool) {
        #expect(GamePlatform.psp.has(title) == isItsOwn)
    }

    @Test func homebrewIsKnownByItsTitle() throws {
        let code = try #require(PSPCode.homebrew(titled: "Lantern"))
        #expect(PSPCode.homebrew(titled: " Lantern\n") == code)
        #expect(PSPCode.homebrew(titled: "Lantern 2") != code)
        #expect(GamePlatform.psp.title(code) != nil)
        #expect(PSPCode.homebrew(titled: "  ") == nil)
    }
}
