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

    @Test func aSessionInARoomFindsItsNetworkAndItsAddressThere() async throws {
        let game = try TribesPadStandIn(), me = LANAddress(10, 13, 0, 2)
        defer { game.remove() }
        var plan = try game.plan("frame wait"), path = ""
        plan.online = OnlineParameters(seat: 2, seats: SeatTable(room: "room", version: 1, seats: []), services: [], lan: LANPlan(address: me, prefixLength: 16, server: nil, natCheck: []))
        _ = try await game.play(plan, on: game.runtime()) { event, session in
            guard case .playable = event else { return }
            let environment = try #require(game.read("env")).split(separator: "\n").map(String.init)
            path = GameLANSocket.path(for: plan.id)
            #expect(environment.contains("TRIBESPAD_LAN_SOCKET=\(path)") && environment.contains("TRIBESPAD_LAN_ADDRESS=10.13.0.2"))
            #expect(FileManager.default.fileExists(atPath: path))
            #expect(await (session.lan() as? GameLAN)?.address == me)
            try await session.send(.stop)
        }
        #expect(!path.isEmpty && !FileManager.default.fileExists(atPath: path))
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
