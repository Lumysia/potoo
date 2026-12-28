@testable import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooS2Arm

private extension S2ArmStandIn {
    func play(_ steps: String, users: [UserSlot: SessionUser]? = nil) async throws -> [EngineEvent] {
        try await play(plan(steps, users: users), on: runtime(saves: saves))
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct S2ArmRuntimeTests {
    private let mine = SavePart.player(.primary)
    private let second = UserSlot.allCases[1]

    @Test func aSaveTheStoreNoLongerHasIsSetAside() async throws {
        let game = try S2ArmStandIn()
        defer { game.remove() }
        _ = try await game.play("frame save:day2 exit:0")
        game.saves.shelf.withLock { $0.here[mine] = "restored" }
        _ = try await game.play("frame exit:0")
        #expect(game.read("loaded") == "restored")
        #expect(game.saves.here[mine] == "restored")
        #expect(ShelfOfSaves.text(in: game.home.previous.appendingPathComponent("bis/user/save/0000000000000001/0")) == "day2")
    }

    @Test func aSaveMadeJustBeforeACrashIsKept() async throws {
        let game = try S2ArmStandIn()
        defer { game.remove() }
        let events = try await game.play("frame save:day2 kill")
        #expect(events.outcome == .killed)
        #expect(game.saves.here[mine] == "day2")
    }

    @Test func aSaveTheEngineCannotReadStopsTheGameAndStaysAsItWas() async throws {
        let game = try S2ArmStandIn()
        defer { game.remove() }
        game.mark(.refuse)
        game.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await game.play("wait frame")
        guard case .launchFailed? = events.outcome else { Issue.record("\(String(describing: events.outcome))"); return }
        #expect(!events.isPlayable)
        #expect(game.saves.here[mine] == "day1")
    }

    @Test func theEngineIsToldWhoPlaysAndWhereThingsAre() async throws {
        let game = try S2ArmStandIn()
        defer { game.remove() }
        _ = try await game.play("frame exit:0", users: [.primary: SessionUser(name: "Ana"), second: SessionUser(name: "Bo")])
        let environment = try #require(game.read("env")), user = S2ArmHome.user(try #require(ShelfOfSaves.users[.primary]))
        for line in ["HOME=\(game.home.url.path)", "S2A_GAME_NAME=Lantern", "S2A_PLAYER_USER=\(user)", "S2A_SAVE_FOLDER=\(game.home.saves.path)/SaveData-\(user)", "S2A_IPHONE_VA=0"] {
            #expect(environment.contains("\(line)\n"), "\(line)")
        }
        #expect(environment.contains(#""folder":"SaveData-\#(S2ArmHome.user(try #require(ShelfOfSaves.users[second])))""#))
        #expect(game.read("argument") == "\(game.build.folder.appendingPathComponent("game").path)\n")
    }
}
