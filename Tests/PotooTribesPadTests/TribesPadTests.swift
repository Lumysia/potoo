@testable import EngineStandIns
import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooPC
import Testing
@testable import PotooTribesPad

@Suite(.serialized, .timeLimit(.minutes(1))) struct TribesPadTests {
    @Test func theGameStartsByItselfInItsOwnFolderWithoutOnlinePlay() async throws {
        let game = try TribesPadStandIn()
        defer { game.remove() }
        #expect(try await game.play(game.plan("frame exit:0"), on: game.runtime()).outcome == .exited)
        let environment = try #require(game.read("env")).split(separator: "\n").filter { $0.hasPrefix("TRIBESPAD_") }
        #expect(environment == ["TRIBESPAD_KEEP_STDIO=1", "TRIBESPAD_LAN_ONLY=1", "TRIBESPAD_PICK=tribes2", "TRIBESPAD_STORAGE=\(game.home.storage.path)"])
    }

    @Test func aNewPlayerStartsWithTheAppsPrefsAndALaterStartWithTheirOwn() async throws {
        let game = try TribesPadStandIn(), runtime = game.runtime()
        defer { game.remove() }
        _ = try await game.play(game.plan("frame save:scout exit:0"), on: runtime)
        #expect(FileManager.default.fileExists(atPath: game.home.prefs.appendingPathComponent("controls.cs").path))
        _ = try await game.play(game.plan("frame exit:0"), on: runtime)
        #expect(game.read("loaded") == "scout")
    }

    @Test(arguments: [("PC-TRIBES-2", true), ("PC-TRIBES--2", false), ("PC-", false), ("PC-TRIBES 2", false), ("PSP-ULUS10041", false)])
    func aPCGameIsKnownByWordsWithHyphens(title: TitleID, isItsOwn: Bool) {
        #expect(GamePlatform.pc.has(title) == isItsOwn)
    }
}
