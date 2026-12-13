import Foundation
import PotooInterface
import Synchronization
import Testing
@testable import PotooNxnative

/// A game that takes DM_FPS_HOLD and DM_RENDER_SCALE at once, like the iOS framework's dm_setting_live.
private final class LiveGame: GameControl {
    let processID: Int32? = nil
    let takes: Set<String>
    let applied = Mutex<[String]>([])

    init(takes: Set<String>) {
        self.takes = takes
    }

    func stop() {}
    func holdInput(_ hold: Bool) {}

    func live(_ env: String, value: String?) async -> Bool {
        guard takes.contains(env) else { return false }
        if let value { applied.withLock { $0.append("\(env)=\(value)") } }
        return true
    }
}

@Suite struct LiveSettingsTests {
    private func settings() throws -> LauncherSettings {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString).json")
        try Data(LauncherSettingsTests.list.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try LauncherSettings(contentsOf: file)
    }

    @Test func theMenuOffersOnlyWhatTheRunningGameTakes() async throws {
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        let game = LiveGame(takes: ["DM_FPS_HOLD", "DM_RENDER_SCALE", "DM_NOT_LISTED"])
        session.attach(game, settings: try settings())
        #expect(await session.liveSettings() == [LauncherSettings.id(of: "DM_FPS_HOLD"), LauncherSettings.id(of: "DM_RENDER_SCALE")])

        try await session.send(.setting(LauncherSettings.id(of: "DM_FPS_HOLD"), .bool(false)))
        try await session.send(.setting(LauncherSettings.id(of: "DM_RENDER_SCALE"), .double(0.75)))
        #expect(game.applied.withLock { $0 } == ["DM_FPS_HOLD=off", "DM_RENDER_SCALE=0.75"])
    }

    @Test func aSettingTheGameCantTakeIsRefused() async throws {
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        let game = LiveGame(takes: ["DM_FPS_HOLD"])
        session.attach(game, settings: try settings())
        await #expect(throws: Reason.unsupported.with(["setting": "engine.nxnative.DM_FPS_TARGET"])) { try await session.send(.setting(LauncherSettings.id(of: "DM_FPS_TARGET"), .string("30"))) }
        await #expect(throws: Reason.unsupported.with(["setting": "engine.nxnative.DM_PSO_MTL4"])) { try await session.send(.setting(SettingID("engine.nxnative.DM_PSO_MTL4"), .bool(true))) }
        await #expect(throws: Reason.malformed.with(["setting": "engine.nxnative.DM_FPS_HOLD"])) { try await session.send(.setting(LauncherSettings.id(of: "DM_FPS_HOLD"), .string("maybe"))) }
        #expect(game.applied.withLock { $0 }.isEmpty)
    }

    @Test func aMacGameTakesNothingLive() async throws {
        let session = NxnativeSession(id: SessionID.random(), base: 0)
        session.attach(AdoptedGame(pid: nil), settings: try settings())
        #expect(await session.liveSettings().isEmpty)
        await #expect(throws: Reason.unsupported.with(["setting": "engine.nxnative.DM_FPS_HOLD"])) { try await session.send(.setting(LauncherSettings.id(of: "DM_FPS_HOLD"), .bool(true))) }
    }
}
