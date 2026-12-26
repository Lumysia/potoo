import Foundation
import GRDB
import PotooFakes
import PotooInterface
import Testing
@testable import PotooSettings

private let game: TitleID = FakeSamples.lanternValley.title

private let modSettings: [SettingDefinition] = [
    SettingDefinition(
        id: "mod.brighter-lanterns.variant",
        kind: .choice([SettingOption(value: .string("warm"), title: "Warm"), SettingOption(value: .string("cold"), title: "Cold")]),
        title: "Lantern colour",
        group: "Brighter Lanterns",
        defaultValue: Varying(.string("warm")),
        scope: .game,
        delivery: .module
    ),
    SettingDefinition(
        id: "mod.brighter-lanterns.glow",
        kind: .range(lower: 0, upper: 1, step: 0.1),
        title: "Glow",
        group: "Brighter Lanterns",
        condition: SettingCondition(setting: "mod.brighter-lanterns.variant", values: [.string("cold")]),
        defaultValue: Varying(.double(0.5)),
        scope: .game,
        delivery: .module
    ),
    SettingDefinition(
        id: "mod.brighter-lanterns.palette",
        kind: .custom("palette-editor"),
        title: "Palette",
        group: "Brighter Lanterns",
        defaultValue: Varying(.data(Data())),
        scope: .game,
        delivery: .module
    ),
]

private func registeredByEveryone() async throws -> SettingsModule {
    let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPad)
    await settings.register(FakeSamples.engineSettings, from: "engine.fake", for: game)
    await settings.register(FakeSamples.appSettings, from: "app", for: nil)
    await settings.register(modSettings, from: "mod.brighter-lanterns", for: game)
    return settings
}

@Suite struct SettingsPageTests {
    @Test func theGlobalPageDrawsEveryGlobalSettingByKind() async throws {
        let page = await SettingsPage.build(from: try await registeredByEveryone(), for: nil)
        let rows = (page.sections + page.more).flatMap(\.rows)
        #expect((page.sections + page.more).map(\.group) == ["Scores", "Saves", "Friends"])
        #expect(!rows.isEmpty && rows.allSatisfy { $0.editor == .toggle })
    }

    @Test func theGlobalPageShowsCommonSettingsAndPutsTheRestBehindMoreChangedOrNot() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac)
        let toggle = { (id: SettingID, group: String, common: Bool) in
            SettingDefinition(id: id, kind: .toggle, title: LocalizedText(["en": id.rawValue]), group: group, isCommon: common, defaultValue: Varying(.bool(false)), delivery: .engine)
        }
        await settings.register([
            toggle("engine.fake.docked", "Game", true),
            toggle("engine.fake.vsync", "Performance", true),
            toggle("engine.fake.shader-log", "Performance", false),
            toggle("engine.fake.rumble", "Controls", false),
        ], from: "engine.fake", for: nil)
        try await settings.set("engine.fake.rumble", to: .bool(true), layer: .person, for: nil)

        let page = await SettingsPage.build(from: settings, for: nil)
        #expect(page.sections.map(\.group) == ["Game", "Performance"])
        #expect(page.sections.flatMap(\.rows).map(\.definition.id) == ["engine.fake.docked", "engine.fake.vsync"])
        #expect(page.more.map(\.group) == ["Performance", "Controls"])
        #expect(page.more.flatMap(\.rows).map(\.definition.id) == ["engine.fake.shader-log", "engine.fake.rumble"])
        #expect((page.sections + page.more).flatMap(\.rows).filter(\.isChanged).map(\.definition.id) == ["engine.fake.rumble"])
    }

    @Test func aGroupInBothBlocksIsTwoSectionsThatCannotBeMistakenForEachOther() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac)
        let toggle = { (id: SettingID, group: String, common: Bool) in
            SettingDefinition(id: id, kind: .toggle, title: LocalizedText(["en": id.rawValue]), group: group, isCommon: common, defaultValue: Varying(.bool(false)), delivery: .engine)
        }
        await settings.register([
            toggle("engine.fake.docked", "Game", true),
            toggle("engine.fake.frames", "Game", false),
            toggle("engine.fake.rumble", "Controls", true),
            toggle("engine.fake.motion", "Controls", false),
        ], from: "engine.fake", for: nil)

        let page = await SettingsPage.build(from: settings, for: nil)
        let all = page.sections + page.more
        #expect(page.sections.map(\.group) == page.more.map(\.group))
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(page.sections.allSatisfy { $0.block == .common })
        #expect(page.more.allSatisfy { $0.block == .more })
        #expect(page.limited(to: ["engine.fake.frames"]).sections.map(\.id) == [SettingsPage.Section.ID(block: .common, group: "Game")])
    }

    @Test func aGamePageDrawsEngineAndModSettingsWithoutCodeForEither() async throws {
        let settings = try await registeredByEveryone()
        try await settings.set("engine.fake.render-scale", to: .double(1.5), layer: .person, for: game)
        let page = await SettingsPage.build(from: settings, for: game, editors: [])
        let all = (page.sections + page.more).flatMap(\.rows)
        let ids = Set(all.map(\.definition.id))
        #expect(ids.isSuperset(of: Set(FakeSamples.engineSettings.map(\.id))))
        #expect(ids.isDisjoint(with: Set(FakeSamples.appSettings.filter { $0.scope == .global }.map(\.id))))
        #expect(ids.contains("mod.brighter-lanterns.variant"))
        #expect(!ids.contains("mod.brighter-lanterns.glow"))

        let shown = Set(page.sections.flatMap(\.rows).map(\.definition.id))
        #expect(shown == ["engine.fake.frame-rate", GameRecordSettings.showScores, GameRecordSettings.shareScores])
        let changed = all.first { $0.definition.id == "engine.fake.render-scale" }
        #expect(changed?.isChanged == true)
        #expect(changed?.resettable == true)

        let palette = all.first { $0.definition.id == "mod.brighter-lanterns.palette" }
        #expect(palette?.editor == .readOnly(Reason.needsNewerApp.with(["editor": "palette-editor"])))
    }

    @Test func aConditionShowsItsSettingOnceMet() async throws {
        let settings = try await registeredByEveryone()
        try await settings.set("mod.brighter-lanterns.variant", to: .string("cold"), layer: .person, for: game)
        let page = await SettingsPage.build(from: settings, for: game, editors: ["palette-editor"])
        let rows = (page.sections + page.more).flatMap(\.rows)
        #expect(rows.contains { $0.definition.id == "mod.brighter-lanterns.glow" && $0.editor == .range(lower: 0, upper: 1, step: 0.1) })
        #expect(rows.contains { $0.definition.id == "mod.brighter-lanterns.palette" && $0.editor == .custom("palette-editor") })
    }

    @Test func aRowKeepsItsPlaceWhateverIsChangedAndOnEveryOpen() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPhone)
        let toggle = { (id: SettingID, on: Bool, condition: SettingCondition?) in
            SettingDefinition(id: id, kind: .toggle, title: LocalizedText(["en": id.rawValue]), group: "Performance", condition: condition, defaultValue: Varying(.bool(on)), delivery: .engine)
        }
        await settings.register([
            toggle("engine.fake.pipelines", false, nil),
            toggle("engine.fake.prebuild", true, SettingCondition(setting: "engine.fake.pipelines", values: [.bool(true)])),
            toggle("engine.fake.shader-log", false, nil),
        ], from: "engine.fake", for: nil)
        let more = { (page: SettingsPage) in page.more.flatMap(\.rows).map(\.definition.id) }

        var page = await SettingsPage.build(from: settings, for: game)
        #expect(page.sections.isEmpty)
        #expect(more(page) == ["engine.fake.pipelines", "engine.fake.shader-log"])

        try await settings.set("engine.fake.pipelines", to: .bool(true), layer: .person, for: game)
        page = await SettingsPage.build(from: settings, for: game)
        #expect(page.sections.isEmpty)
        #expect(more(page) == ["engine.fake.pipelines", "engine.fake.prebuild", "engine.fake.shader-log"])
        #expect(page.more.flatMap(\.rows).map(\.isChanged) == [true, false, false])

        try await settings.set("engine.fake.prebuild", to: .bool(false), layer: .person, for: game)
        page = await SettingsPage.build(from: settings, for: game)
        #expect(page.sections.isEmpty)
        #expect(more(page) == ["engine.fake.pipelines", "engine.fake.prebuild", "engine.fake.shader-log"])

        try await settings.set("engine.fake.pipelines", to: nil, layer: .person, for: game)
        page = await SettingsPage.build(from: settings, for: game)
        #expect(page.sections.isEmpty)
        #expect(more(page) == ["engine.fake.pipelines", "engine.fake.shader-log"])
    }

    @Test(arguments: [
        (SettingKind.toggle, SettingValue.bool(false), SettingValue.bool(true)),
        (SettingKind.choice([SettingOption(value: .string("low"), title: "Low"), SettingOption(value: .string("high"), title: "High")]), SettingValue.string("low"), SettingValue.string("high")),
        (SettingKind.range(lower: 0.5, upper: 2, step: 0.5), SettingValue.double(1), SettingValue.double(1.5)),
    ])
    func everyKindOfRowStaysWhereItIsWhenChanged(kind: SettingKind, original: SettingValue, changed: SettingValue) async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .iPhone)
        let ids: [SettingID] = ["engine.fake.a", "engine.fake.b", "engine.fake.c"]
        await settings.register(ids.enumerated().map { index, id in
            SettingDefinition(id: id, kind: kind, title: LocalizedText(["en": id.rawValue]), group: "Performance", isCommon: index == 0, defaultValue: Varying(original), delivery: .engine)
        }, from: "engine.fake", for: nil)
        let places = { (page: SettingsPage) in [page.sections.flatMap(\.rows).map(\.definition.id), page.more.flatMap(\.rows).map(\.definition.id)] }
        let before = places(await SettingsPage.build(from: settings, for: game))
        #expect(before == [["engine.fake.a"], ["engine.fake.b", "engine.fake.c"]])

        for id in ids {
            try await settings.set(id, to: changed, layer: .person, for: game)
            let page = await SettingsPage.build(from: settings, for: game)
            #expect(places(page) == before)
            #expect((page.sections + page.more).flatMap(\.rows).first { $0.definition.id == id }?.isChanged == true)
        }
        for id in ids {
            try await settings.set(id, to: nil, layer: .person, for: game)
            #expect(places(await SettingsPage.build(from: settings, for: game)) == before)
        }
    }

    @Test func aDependentSettingSitsUnderTheSettingItDependsOn() async throws {
        let settings = try SettingsModule(database: try DatabaseQueue(), deviceClass: .mac)
        await settings.register([
            SettingDefinition(id: "engine.fake.prebuild", kind: .toggle, title: "Prebuild", group: "Performance", condition: SettingCondition(setting: "engine.fake.pipelines", values: [.bool(true)]), defaultValue: Varying(.bool(true)), delivery: .engine),
            SettingDefinition(id: "engine.fake.vsync", kind: .toggle, title: "V-Sync", group: "Performance", isCommon: true, defaultValue: Varying(.bool(true)), delivery: .engine),
            SettingDefinition(id: "engine.fake.pipelines", kind: .toggle, title: "Pipelines", group: "Performance", isCommon: true, defaultValue: Varying(.bool(true)), delivery: .engine),
        ], from: "engine.fake", for: nil)
        let page = await SettingsPage.build(from: settings, for: nil)
        #expect(page.sections.flatMap(\.rows).map(\.definition.id) == ["engine.fake.vsync", "engine.fake.pipelines", "engine.fake.prebuild"])
        #expect(page.more.isEmpty)
    }

    @Test func theSameBuilderDrawsTheFakeStore() async throws {
        let world = FakeWorld()
        let fake = FakeSettings(world: world, person: "person-a", deviceClass: .iPhone)
        await fake.register(modSettings, from: "mod.brighter-lanterns", for: game)
        let page = await SettingsPage.build(from: fake, for: game)
        #expect((page.sections + page.more).flatMap(\.rows).count == 2)
    }
}
