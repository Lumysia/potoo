import Foundation
import PotooGameApps
import PotooInterface
import PotooTestSupport
import Testing
@testable import EngineStandIns
@testable import PotooPPSSPP

@Suite(.serialized, .timeLimit(.minutes(1))) struct PSPRoomTests {
    private static let me = LANAddress(10, 13, 0, 2)

    @Test func aSessionInARoomTellsTheEngineWhoItIsThere() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        var plan = try game.plan("frame wait")
        let lan = LANPlan(address: Self.me, prefixLength: 16, server: LANAddress(10, 13, 255, 252), natCheck: [])
        plan.online = OnlineParameters(seat: 2, seats: SeatTable(room: "room", version: 1, seats: []), services: [.pspAdhoc], lan: lan)
        let runtime = game.runtime()
        #expect(await runtime.onlineServices(of: game.build) == [.pspAdhoc])
        var path = ""
        _ = try await game.play(plan, on: runtime) { event, session in
            guard case .playable = event else { return }
            let config = try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8))
            #expect(config.mac == "02:00:0a:0d:00:02")
            #expect(config.groupServer == "10.13.255.252")
            path = try #require(config.lan)
            #expect(FileManager.default.fileExists(atPath: path))
            #expect(await (session.lan() as? GameLAN)?.address == Self.me)
            try await session.send(.stop)
        }
        #expect(!path.isEmpty && !FileManager.default.fileExists(atPath: path))
        _ = try await game.play(game.plan("frame exit:0"), on: runtime)
        let alone = try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8))
        #expect(alone.lan == nil && alone.mac == nil && alone.groupServer == nil)
    }
}
