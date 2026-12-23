import struct BurrowCore.LatestRecords
import BurrowFake
import Foundation
import GRDB
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooSettings

private let game: TitleID = FakeSamples.lanternValley.title
private let renderScale: SettingID = "engine.fake.render-scale"
private let choices = LatestRecords<String, SettingChoice>(SettingChoice.self)

@MainActor private func registeredBurrow() async throws -> FakeBurrow {
    let burrow = FakeBurrow(.fresh("Mira"))
    try await burrow.burrow.data.register(DataKinds.all)
    return burrow
}

private func settled(_ settings: SettingsModule, _ setting: SettingID, for title: TitleID?, until expected: SettingValue) async -> ResolvedSetting? {
    try? await eventually { await settings.value(of: setting, for: title)?.value == expected }
    return await settings.value(of: setting, for: title)
}

@MainActor @Suite struct SettingsSyncTests {
    @Test func choicesMadeBeforeBurrowExistsAreHandedOverOnAttach() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPhone)
        await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: game)
        try await settings.set(renderScale, to: .double(1.5), layer: .person, for: nil)
        try await settings.set(renderScale, to: .double(0.75), layer: .deviceClass, for: game)
        try await settings.set(renderScale, to: .double(2), layer: .device, for: game)

        let burrow = try await registeredBurrow()
        await settings.connect(burrow.burrow.data)
        let synced = try await burrow.burrow.data.values(in: choices)
        #expect(Set(synced.values) == [
            SettingChoice(setting: renderScale, layer: .person, value: .double(1.5)),
            SettingChoice(setting: renderScale, title: game, layer: .deviceClass(.iPhone), value: .double(0.75)),
        ])
    }

    @Test func anotherDevicesChoiceArrives() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPad)
        await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: game)
        let burrow = try await registeredBurrow()
        await settings.connect(burrow.burrow.data)

        let fromPhone = SettingChoice(setting: renderScale, title: game, layer: .person, value: .double(1.25))
        try await burrow.burrow.data.set(fromPhone, for: fromPhone.recordKey, in: choices)
        #expect(await settled(settings, renderScale, for: game, until: .double(1.25)) == ResolvedSetting(value: .double(1.25), layer: .person))

        let phoneClass = SettingChoice(setting: renderScale, title: game, layer: .deviceClass(.iPhone), value: .double(0.5))
        try await burrow.burrow.data.set(phoneClass, for: phoneClass.recordKey, in: choices)
        let next = SettingChoice(setting: renderScale, title: game, layer: .person, value: .double(1.5))
        try await burrow.burrow.data.set(next, for: next.recordKey, in: choices)
        #expect(await settled(settings, renderScale, for: game, until: .double(1.5)) == ResolvedSetting(value: .double(1.5), layer: .person))

        let cleared = SettingChoice(setting: renderScale, title: game, layer: .person, value: nil)
        try await burrow.burrow.data.set(cleared, for: cleared.recordKey, in: choices)
        #expect(await settled(settings, renderScale, for: game, until: .double(1)) == ResolvedSetting(value: .double(1), layer: .registered))
    }

    @Test func onlyTheChoiceThatChangedIsAnnounced() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPad)
        await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: game)
        let burrow = try await registeredBurrow()
        await settings.connect(burrow.burrow.data)
        let shared = SettingChoice(setting: renderScale, layer: .person, value: .double(1.5))
        try await burrow.burrow.data.set(shared, for: shared.recordKey, in: choices)
        #expect(await settled(settings, renderScale, for: nil, until: .double(1.5))?.value == .double(1.5))

        var changes = settings.changes().makeAsyncIterator()
        let other = try #require(FakeSamples.engineSettings.first { $0.id != renderScale && $0.layers.contains(.person) })
        let chosen = SettingChoice(setting: other.id, layer: .person, value: other.defaultValue[.iPad])
        try await burrow.burrow.data.set(chosen, for: chosen.recordKey, in: choices)
        #expect(await changes.next() == other.id)
        let last = SettingChoice(setting: "engine.fake.last", layer: .person, value: .bool(true))
        try await burrow.burrow.data.set(last, for: last.recordKey, in: choices)
        #expect(await changes.next() == last.setting, "what was known already says nothing")
    }

    @Test func aClearedChoiceIsSyncedAsAClear() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac)
        await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: game)
        let burrow = try await registeredBurrow()
        await settings.connect(burrow.burrow.data)
        try await settings.set(renderScale, to: .double(2), layer: .person, for: game)
        try await settings.set(renderScale, to: .double(1), layer: .person, for: game)
        let synced = try await burrow.burrow.data.values(in: choices)
        #expect(synced.values.map(\.value) == [nil])
    }
}
