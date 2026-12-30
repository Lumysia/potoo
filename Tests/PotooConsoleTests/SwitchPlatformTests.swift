import PotooConsole
import PotooInterface
import Testing

@Suite struct SwitchPlatformTests {
    @Test func aTitleIsSixteenDigitsAndNothingElse() {
        let platform = GamePlatform.nintendoSwitch
        #expect(platform.title("0100f2c0115b6000") == "0100F2C0115B6000")
        #expect(platform.has("0400000000010000"))
        #expect(!platform.has("SWITCH-0100F2C0115B6000") && !platform.has("KITE-LANTERN") && !platform.has("0100F2C0115B600") && !platform.has("0100F2C0115B600G"))
    }
}
