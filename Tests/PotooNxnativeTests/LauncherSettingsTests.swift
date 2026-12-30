import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct LauncherSettingsTests {
    private func settings() throws -> LauncherSettings {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("launcher-\(UUID().uuidString).json")
        try Data(NxnativeStandIn.settings.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try LauncherSettings(contentsOf: file)
    }

    @Test func rowsBecomeRegisteredEngineSettings() throws {
        let definitions = try settings().definitions
        #expect(definitions.map(\.id.rawValue) == ["engine.nxnative.DM_FPS_TARGET", "engine.nxnative.DM_RENDER_SCALE", "engine.nxnative.DM_FPS_HOLD", "engine.nxnative.DM_RUMBLE_STRENGTH", "engine.nxnative.DM_PSO_PREBUILD"])
        let frameRate = try #require(definitions.first)
        #expect(frameRate.isCommon)
        #expect(frameRate.group == "Game")
        #expect(frameRate.delivery == .engine)
        #expect(frameRate.accepts(.string("30")))
        #expect(!frameRate.accepts(.string("45")))
        #expect(definitions[1].accepts(.double(0.75)))
        #expect(definitions[2].defaultValue == Varying(.bool(true)))
        #expect(definitions[3].condition == SettingCondition(setting: LauncherSettings.id(of: "DM_FPS_HOLD"), values: [.bool(true)]))
    }

    @Test func pipelinePrebuildIsOffUnlessThePlayerTurnsItOn() throws {
        let settings = try settings()
        let prebuild = try #require(settings.definitions.first { $0.id == LauncherSettings.id(of: "DM_PSO_PREBUILD") })
        #expect(prebuild.defaultValue == Varying(.bool(false)))
        #expect(settings.environment([prebuild.id: .bool(false)])["DM_PSO_PREBUILD"] == "0")
        #expect(settings.environment([prebuild.id: .bool(true)])["DM_PSO_PREBUILD"] == "1")
    }

    @Test func consoleModeFollowsTheGameExceptOnAnIPhone() throws {
        for (profile, device, expected) in [("1", DeviceClass.mac, "1"), ("1", .iPad, "1"), ("1", .iPhone, "0"), ("0", .mac, "0"), ("0", .iPhone, "0")] {
            let settings = LauncherSettings(rows: [LauncherSettings.Row(env: "DM_OPMODE", kind: "choice", label: "Console mode", default: profile, options: [["1", "Docked"], ["0", "Handheld"]])])
            let definition = try #require(settings.definitions.first)
            #expect(definition.defaultValue[device] == .string(expected))
            #expect(settings.environment([definition.id: definition.defaultValue[device]]) == ["DM_OPMODE": expected])
        }
    }

    @Test func anOldAssignmentBecomesTheSettingItStandsFor() throws {
        let settings = try settings()
        #expect(settings.setting("DM_FPS_TARGET", text: "30")! == (LauncherSettings.id(of: "DM_FPS_TARGET"), .string("30")))
        #expect(settings.setting("DM_FPS_HOLD", text: "off")! == (LauncherSettings.id(of: "DM_FPS_HOLD"), .bool(false)))
        #expect(settings.setting("DM_RENDER_SCALE", text: "0.75")! == (LauncherSettings.id(of: "DM_RENDER_SCALE"), .double(0.75)))
        #expect(settings.setting("DM_FPS_TARGET", text: "45") == nil)
        #expect(settings.setting("DM_NETWORK", text: "lan") == nil)
        #expect(settings.setting("DM_LANG", text: "zh-Hans") == nil)
    }

    @Test func valuesGoBackAsTheSwitchesTakeThem() throws {
        let environment = try settings().environment([
            LauncherSettings.id(of: "DM_FPS_TARGET"): .string("30"),
            LauncherSettings.id(of: "DM_RENDER_SCALE"): .double(0.75),
            LauncherSettings.id(of: "DM_FPS_HOLD"): .bool(false),
            SettingID("engine.other.DM_FPS_TARGET"): .string("60"),
        ])
        #expect(environment == ["DM_FPS_TARGET": "30", "DM_RENDER_SCALE": "0.75", "DM_FPS_HOLD": "off"])
    }

    @Test func noListMeansNoSettings() throws {
        #expect(try LauncherSettings(contentsOf: URL(fileURLWithPath: "/nonexistent/launcher.json")).definitions.isEmpty)
    }
}
