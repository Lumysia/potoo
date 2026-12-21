import PotooAppModel
import PotooFakes
import PotooInterface
import PotooSettings
import Testing

@Suite(.timeLimit(.minutes(1)))
struct AppearanceModelTests {
    private static func settings(in world: FakeWorld, on deviceClass: DeviceClass) async -> FakeSettings {
        let settings = FakeSettings(world: world, person: FakeScenario.player, deviceClass: deviceClass)
        await settings.register([AccentTheme.definition], from: "appearance", for: nil)
        await settings.register(FakeSamples.appSettings, from: "app", for: nil)
        return settings
    }

    @Test func anAccentChosenOnOneDeviceIsTheAccentOnThePlayersOtherDevices() async {
        let world = FakeWorld()
        let phone = AppearanceModel(settings: await Self.settings(in: world, on: .iPhone))
        let mac = AppearanceModel(settings: await Self.settings(in: world, on: .mac))
        await mac.reload()
        #expect(mac.accent == .system)

        await phone.choose(.plum)
        #expect(phone.failure == nil)
        #expect(phone.accent == .plum)
        await mac.reload()
        #expect(mac.accent == .plum)

        await phone.choose(.system)
        await mac.reload()
        #expect(mac.accent == .system)
    }

    @Test func aThemeThisVersionDoesNotKnowIsTheSystemAccent() {
        #expect(AccentTheme(.string("aurora")) == .system)
        #expect(AccentTheme(.int(2)) == .system)
        #expect(AccentTheme(nil) == .system)
        #expect(AccentTheme(.string("teal")) == .teal)
    }

    @Test func theAccentIsNeitherOnTheGameSettingsPagesNorSetForAGame() async throws {
        let settings = await Self.settings(in: FakeWorld(), on: .iPhone)
        let page = await SettingsPage.build(from: settings, for: nil)
        #expect(!(page.sections + page.more).flatMap(\.rows).contains { $0.definition.id == AccentTheme.setting })
        await #expect(throws: Reason.settingGlobalOnly) {
            try await settings.set(AccentTheme.setting, to: .string("rose"), layer: .person, for: FakeSamples.lanternValley.title)
        }
    }
}
