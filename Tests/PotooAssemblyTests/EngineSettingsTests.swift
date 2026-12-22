import PotooInterface
import Testing
@testable import PotooAssembly

@MainActor @Suite struct EngineSettingsTests {
    private func mode(_ value: String) -> SettingDefinition {
        SettingDefinition(id: "engine.fake.mode", kind: .text, title: "Mode", group: "Game", defaultValue: Varying(.string(value)), delivery: .engine)
    }

    @Test func everyGameKeepsItsOwnDefaultsWhicheverComesFirst() {
        let games: [(title: TitleID, definitions: [SettingDefinition])] = [("0100000000aa0000", [mode("handheld")]), ("0100000000bb0000", [mode("docked")]), ("0100000000cc0000", [mode("docked")])]
        let registered = EngineSettings.registrations(of: games)
        #expect(registered == [nil: [mode("docked")], "0100000000aa0000": [mode("handheld")], "0100000000bb0000": [mode("docked")], "0100000000cc0000": [mode("docked")]])
    }
}
