@testable import EngineStandIns
import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative
import PotooPSP
import PotooTestSupport
import Testing
@testable import PotooPPSSPP

@Suite(.serialized, .timeLimit(.minutes(1))) struct PSPAppTests {
    private let mine = SavePart.player(.primary)

    @Test func theAppIsToldWhatToPlayAndWhere() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        let events = try await game.play(game.plan("frame exit:0"), on: game.runtime())
        #expect(events.outcome == .exited)
        let config = try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8))
        #expect(config.game == game.build.folder.appendingPathComponent("game.iso").path)
        #expect(config.assets == game.build.folder.appendingPathComponent("assets").path)
        #expect(config.memory == game.home.memory(of: ShelfOfSaves.users[.primary]!).path)
        #expect(config.name == "Ana")
        #expect(config.layer && config.jit)
    }

    @Test func aGamePlaysOnFromThePlayersSaveAndPutsItBack() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        game.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await game.play(game.plan("frame save:day2 exit:0"), on: game.runtime())
        #expect(game.read("loaded") == "day1")
        #expect(events.commits.count == 1)
        #expect(game.saves.here[mine] == "day2")
    }

    @Test func aGameAskedToStopEndsWellAndKeepsItsLastSave() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        let events = try await game.play(game.plan("frame save:day2 wait"), on: game.runtime()) { event, session in
            guard case .playable = event else { return }
            try await eventually { game.saves.here[mine] == "day2" }
            try await session.send(.stop)
        }
        #expect(events.outcome == .exited)
        #expect(game.saves.here[mine] == "day2")
    }

    @Test func aSaveCutShortByACrashDoesNotReplaceTheOneBefore() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        game.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await game.play(game.plan("save:half crash"), on: game.runtime())
        #expect(events.commits.isEmpty)
        #expect(game.saves.here[mine] == "day1")
    }

    @Test(arguments: [("first frame\nended\n", 0), ("failed: unreadable\nended\n", 1), ("first frame\n", nil)] as [(String, Int32?)])
    func howAGameEndedIsReadFromWhatItSaidLast(_ said: String, _ status: Int32?) throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        try game.home.prepare()
        try Data(said.utf8).write(to: game.home.log)
        #expect(game.home.exit(of: 1)?.status == status)
    }

    @Test func onlyAWholeGameIsStarted() async throws {
        let game = try PSPStandIn(), mac = DeviceInfo(id: "mac", deviceClass: .mac, os: OSVersion(27), gpuArchitecture: "applegpu_g15s")
        defer { game.remove() }
        let runtime = game.runtime()
        #expect(await runtime.launchBlocker(of: game.build, on: mac) == nil)
        try FileManager.default.removeItem(at: game.program)
        #expect(await runtime.launchBlocker(of: game.build, on: mac)?.code == Reason.damagedFile.code)
        try FileManager.default.removeItem(at: game.build.folder.appendingPathComponent("game.iso"))
        #expect(await runtime.launchBlocker(of: game.build, on: mac)?.code == Reason.notInstalled.code)
    }

    @Test func clearingTheCacheLeavesTheSaves() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        let runtime = game.runtime(), memory = game.home.memory(of: ShelfOfSaves.users[.primary]!)
        _ = try await game.play(game.plan("frame save:day2 exit:0"), on: runtime)
        let cache = memory.appendingPathComponent("PSP/SYSTEM/CACHE", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("shader".utf8).write(to: cache.appendingPathComponent("a.glshadercache"))
        #expect(await runtime.cacheBytes(of: PSPStandIn.title) == 6)
        try await runtime.clearCache(of: PSPStandIn.title)
        #expect(await runtime.cacheBytes(of: PSPStandIn.title) == 0)
        #expect(ShelfOfSaves.text(in: memory.appendingPathComponent("PSP/SAVEDATA", isDirectory: true)) == "day2")
    }
}
