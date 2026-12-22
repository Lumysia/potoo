import Foundation
import GRDB
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSettings

private let game: TitleID = FakeSamples.lanternValley.title
private let frameRate: SettingID = "engine.fake.frame-rate"
private let renderScale: SettingID = "engine.fake.render-scale"
private let alwaysAsk: SettingID = "app.saves.always-ask"

private func module(_ database: DatabaseQueue = try! DatabaseQueue(), on deviceClass: DeviceClass = .iPhone) async throws -> SettingsModule {
    let settings = try SettingsModule(database: database, deviceClass: deviceClass)
    await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: game)
    await settings.register(FakeSamples.appSettings, from: "app", for: nil)
    return settings
}

private func storedRows(_ database: DatabaseQueue) throws -> Int {
    try database.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM settings_value") ?? 0 }
}

@Suite struct LayeredValues {
    @Test func laterLayersWin() async throws {
        let settings = try await module()
        #expect(await settings.value(of: frameRate, for: game) == ResolvedSetting(value: .int(30), layer: .registered))

        try await settings.set(frameRate, to: .int(60), layer: .recommended, for: game)
        #expect(await settings.value(of: frameRate, for: game)?.layer == .recommended)

        try await settings.set(renderScale, to: .double(1.5), layer: .person, for: nil)
        try await settings.set(renderScale, to: .double(2), layer: .person, for: game)
        #expect(await settings.value(of: renderScale, for: game) == ResolvedSetting(value: .double(2), layer: .person))

        try await settings.set(renderScale, to: .double(0.75), layer: .deviceClass, for: nil)
        #expect(await settings.value(of: renderScale, for: game) == ResolvedSetting(value: .double(0.75), layer: .deviceClass))

        try await settings.set(renderScale, to: .double(1.25), layer: .device, for: game)
        #expect(await settings.value(of: renderScale, for: game) == ResolvedSetting(value: .double(1.25), layer: .device))

        let session = await settings.resolve(for: game, delivery: .engine, session: [renderScale: .double(0.5)])
        #expect(session == [frameRate: .int(60), renderScale: .double(0.5)])
    }

    @Test func deviceClassValuesStayWithTheirClass() async throws {
        let database = try DatabaseQueue()
        let phone = try await module(database, on: .iPhone)
        try await phone.set(renderScale, to: .double(0.75), layer: .deviceClass, for: nil)
        let mac = try SettingsModule(database: database, deviceClass: .mac)
        #expect(await mac.value(of: renderScale, for: game) == ResolvedSetting(value: .double(1), layer: .registered))
        #expect(await mac.value(of: frameRate, for: game)?.value == .int(60))
    }

    @Test func sessionValuesNeedTheSessionLayer() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPhone)
        var fixed = FakeSamples.engineSettings[1]
        fixed.layers = [.registered, .person]
        await settings.register([fixed], from: "engine.fake", for: game)
        let values = await settings.resolve(for: game, delivery: .engine, session: [renderScale: .double(2)])
        #expect(values[renderScale] == .double(1))
        await #expect(throws: Reason.settingLayerNotAllowed.with(["layer": "device"])) {
            try await settings.set(renderScale, to: .double(2), layer: .device, for: game)
        }
    }
}

@Suite struct OnlyDifferencesAreStored {
    @Test func aValueEqualToTheLayerBelowIsNotStored() async throws {
        let database = try DatabaseQueue()
        let settings = try await module(database)
        try await settings.set(frameRate, to: .int(30), layer: .person, for: game)
        #expect(try storedRows(database) == 0)
        #expect(await settings.value(of: frameRate, for: game)?.layer == .registered)
    }

    @Test func aChangedDefaultFlowsThrough() async throws {
        let settings = try await module()
        try await settings.set(frameRate, to: .int(30), layer: .person, for: game)
        var newer = FakeSamples.engineSettings
        newer[0].defaultValue = Varying(.int(60))
        await settings.register(newer, from: "engine.fake", for: game)
        #expect(await settings.value(of: frameRate, for: game) == ResolvedSetting(value: .int(60), layer: .registered))
    }

    @Test func aGameValueEqualToTheGlobalOneFollowsIt() async throws {
        let database = try DatabaseQueue()
        let settings = try await module(database)
        try await settings.set(renderScale, to: .double(1.5), layer: .person, for: nil)
        try await settings.set(renderScale, to: .double(1.5), layer: .person, for: game)
        #expect(try storedRows(database) == 1)
        try await settings.set(renderScale, to: .double(2), layer: .person, for: nil)
        #expect(await settings.value(of: renderScale, for: game)?.value == .double(2))
    }

    @Test func settingTheSameValueAsBelowClearsAnEarlierChoice() async throws {
        let database = try DatabaseQueue()
        let settings = try await module(database)
        try await settings.set(renderScale, to: .double(2), layer: .device, for: game)
        #expect(try storedRows(database) == 1)
        try await settings.set(renderScale, to: .double(1), layer: .device, for: game)
        #expect(try storedRows(database) == 0)
    }
}

@Suite struct Validation {
    @Test func valuesOutsideTheRegistrationAreRefused() async throws {
        let settings = try await module()
        await #expect(throws: Reason.settingValueInvalid) {
            try await settings.set(frameRate, to: .int(45), layer: .person, for: game)
        }
        await #expect(throws: Reason.settingValueInvalid) {
            try await settings.set(renderScale, to: .double(3), layer: .person, for: game)
        }
        await #expect(throws: Reason.settingGlobalOnly) {
            try await settings.set(alwaysAsk, to: .bool(true), layer: .person, for: game)
        }
        await #expect(throws: Reason.notFound) {
            try await settings.set("engine.fake.missing", to: .bool(true), layer: .person, for: game)
        }
    }

    @Test func aValueAnUpdateNoLongerOffersIsIgnoredButKept() async throws {
        let database = try DatabaseQueue()
        let settings = try await module(database)
        try await settings.set(frameRate, to: .int(60), layer: .person, for: game)
        var updated = FakeSamples.engineSettings
        updated[0].kind = .choice([SettingOption(value: .int(30), title: "30 fps"), SettingOption(value: .int(40), title: "40 fps")])
        await settings.register(updated, from: "engine.fake", for: game)
        #expect(await settings.value(of: frameRate, for: game)?.layer == .registered)
        #expect(try storedRows(database) == 1)
    }

    @Test func registrationsSurviveARestart() async throws {
        let database = try DatabaseQueue()
        _ = try await module(database)
        let reopened = try SettingsModule(database: database, deviceClass: .iPhone)
        #expect(await reopened.definitions(for: game).map(\.id).contains(frameRate))
        await reopened.register([], from: "engine.fake", for: game)
        #expect(await reopened.definitions(for: game).map(\.id).contains(frameRate) == false)
    }
}

@Suite struct EachGameHasItsOwnDefaults {
    private let other: TitleID = "0100000000aa0000"
    private let mode: SettingID = "engine.fake.mode"
    private let extra: SettingID = "engine.fake.extra"

    private func definition(_ id: SettingID, _ value: String) -> SettingDefinition {
        SettingDefinition(id: id, kind: .choice(["docked", "handheld"].map { SettingOption(value: .string($0), title: LocalizedText(["en": $0])) }), title: "Mode", group: "Game", defaultValue: Varying(.string(value)), delivery: .engine)
    }

    private func stores() throws -> [any SettingsStore] {
        [try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac), FakeSettings(world: FakeWorld(), person: "person-a", deviceClass: .mac)]
    }

    @Test func aGamesOwnListStandsInPlaceOfTheSharedOne() async throws {
        for settings in try stores() {
            await settings.register([definition(mode, "handheld")], from: "engine.fake", for: nil)
            await settings.register([nil: [definition(mode, "handheld"), definition(extra, "docked")], game: [definition(mode, "docked")], other: [definition(mode, "handheld")]], from: "engine.fake")
            #expect(await settings.resolve(for: game, delivery: .engine, session: [:]) == [mode: .string("docked")])
            #expect(await settings.resolve(for: other, delivery: .engine, session: [:]) == [mode: .string("handheld")])
            #expect(Set(await settings.definitions(for: nil).map(\.id)) == [mode, extra])
            let page = await SettingsPage.build(from: settings, for: game)
            #expect((page.sections + page.more).flatMap(\.rows).allSatisfy { !$0.changedForGame })

            await settings.register([nil: [definition(mode, "handheld")], other: [definition(mode, "handheld")]], from: "engine.fake")
            #expect(await settings.value(of: mode, for: game)?.value == .string("handheld"))
        }
    }

    @Test func aChoiceForEveryGameIsKeptWhereGamesDiffer() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac)
        await settings.register([nil: [definition(mode, "handheld")], game: [definition(mode, "docked")]], from: "engine.fake")
        try await settings.set(mode, to: .string("handheld"), layer: .person, for: nil)
        #expect(await settings.value(of: mode, for: game) == ResolvedSetting(value: .string("handheld"), layer: .person))
        try await settings.set(mode, to: nil, layer: .person, for: nil)
        #expect(await settings.value(of: mode, for: game)?.value == .string("docked"))
    }

    @Test func aChoiceForOneGameShowsAsChangedWhateverTheSharedDefaultIs() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac)
        await settings.register([nil: [definition(mode, "handheld")], game: [definition(mode, "docked")]], from: "engine.fake")
        try await settings.set(mode, to: .string("handheld"), layer: .person, for: game)
        let page = await SettingsPage.build(from: settings, for: game)
        #expect(page.sections.flatMap(\.rows).map(\.changedForGame) == [true])
    }
}
