import Foundation
import PotooGameApps
import PotooGameAppsSupport
import PotooInterface
import PotooNxnative
import Testing
@testable import PotooS2Arm

@Suite(.serialized, .timeLimit(.minutes(1))) struct S2ArmRuntimeTests {
    private let mine = SavePart.player(.primary)
    private let second = UserSlot.allCases[1]

    @Test func theGameReadsTheSharedSaveAndEverySessionBeginsFromIt() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        game.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await game.play("frame save:day2 exit:0")
        #expect(game.read("loaded") == "day1")
        #expect(events.isPlayable)
        #expect(events.commits.map(\.digest) == ["day2"])
        #expect(events.outcome == .exited)

        game.saves.shelf.withLock { $0.here[mine] = "restored" }
        _ = try await game.play("frame exit:0")
        #expect(game.read("loaded") == "restored")
        #expect(game.saves.here[mine] == "restored")
        #expect(ShelfOfSaves.text(in: game.home.previous.appendingPathComponent("bis/user/save/0000000000000001/0")) == "day2")
    }

    @Test func aSaveMadeJustBeforeACrashIsKept() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let events = try await game.play("frame save:day2 kill")
        #expect(events.outcome == .killed)
        #expect(game.saves.here[mine] == "day2")
    }

    @Test func thePlayersAndTheDevicesSavesStayApart() async throws {
        let game = try FakeGame(kinds: [.player, .device])
        defer { game.remove() }
        game.saves.shelf.withLock { $0.here = [mine: "resident", .device: "island"] }
        let events = try await game.play("frame save:moved device:grown exit:0")
        #expect(game.read("loaded") == "residentisland")
        #expect(Set(events.commits.map(\.part)) == [mine, .device])
        #expect(game.saves.here == [mine: "moved", .device: "grown"])
    }

    @Test func aGameWithOnlyADeviceSaveReadsItAsTheOneSave() async throws {
        let game = try FakeGame(kinds: [.device])
        defer { game.remove() }
        game.saves.shelf.withLock { $0.here[.device] = "island" }
        _ = try await game.play("frame save:house exit:0")
        #expect(game.read("loaded") == "island")
        #expect(game.saves.here == [.device: "house"])
    }

    @Test func aSaveTheEngineCannotReadStopsTheGameAndStaysAsItWas() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        game.mark("refuse")
        game.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await game.play("wait frame")
        guard case .launchFailed? = events.outcome else { Issue.record("\(String(describing: events.outcome))"); return }
        #expect(!events.isPlayable)
        #expect(game.saves.here[mine] == "day1")
    }

    @Test func theEngineIsToldWhoPlaysAndWhereThingsAre() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        _ = try await game.play("frame exit:0", users: [.primary: SessionUser(name: "Ana"), second: SessionUser(name: "Bo")])
        let environment = try #require(game.read("env")), user = S2ArmHome.user(try #require(ShelfOfSaves.users[.primary]))
        for line in ["HOME=\(game.home.url.path)", "S2A_GAME_NAME=Lantern", "S2A_PLAYER_USER=\(user)", "S2A_SAVE_FOLDER=\(game.home.saves.path)/SaveData-\(user)", "S2A_IPHONE_VA=0"] {
            #expect(environment.contains("\(line)\n"), "\(line)")
        }
        #expect(environment.contains(#""folder":"SaveData-\#(S2ArmHome.user(try #require(ShelfOfSaves.users[second])))""#))
        #expect(game.read("argument") == "\(game.build.folder.appendingPathComponent("game").path)\n")
    }

    @Test func stoppingEndsTheGame() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let events = try await game.play("frame wait", during: { event, session in
            if case .playable = event { try await session.send(.stop) }
        })
        #expect(events.outcome == .exited)
    }

    @Test func clearingTheCacheKeepsTheSaves() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        _ = try await game.play("frame save:day2 exit:0")
        try Data("pso".utf8).write(to: game.home.cache.appendingPathComponent("pso/one"))
        let runtime = game.runtime()
        #expect(await runtime.cacheBytes(of: FakeGame.title) == 3)
        try await runtime.clearCache(of: FakeGame.title)
        #expect(await runtime.cacheBytes(of: FakeGame.title) == 0)
        #expect(FileManager.default.fileExists(atPath: game.home.storage.path))
    }
}
