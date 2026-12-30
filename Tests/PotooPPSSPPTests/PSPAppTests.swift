@testable import EngineStandIns
import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping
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

    @Test func theEngineFollowsCheatsTexturesAndSettings() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        let cheats = game.root.appendingPathComponent("cheats", isDirectory: true), pack = game.root.appendingPathComponent("pack", isDirectory: true)
        for (folder, name) in [(cheats, "ULUS10041.ini"), (pack, "textures.ini")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(name.utf8).write(to: folder.appendingPathComponent(name))
        }
        var plan = try game.plan("frame wait")
        plan.overlays = [LaunchOverlay(entry: "cheats", role: .cheats, location: cheats), LaunchOverlay(entry: "pack", role: .gameFiles, location: pack)]
        plan.settings = ["engine.ppsspp.scale": .int(2), "engine.ppsspp.confirm": .string("circle"), "engine.other.scale": .int(9)]
        let stick = game.home.memory(of: ShelfOfSaves.users[.primary]!).appendingPathComponent("PSP", isDirectory: true)
        func settings() throws -> [String: String] {
            let read = try JSONSerialization.jsonObject(with: Data(contentsOf: game.home.settings)) as? [String: Any]
            return read?.mapValues { "\($0)" } ?? [:]
        }
        let runtime = game.runtime()
        _ = try await game.play(plan, on: runtime) { event, session in
            guard case .playable = event else { return }
            #expect(try String(contentsOf: stick.appendingPathComponent("Cheats/ULUS10041.ini"), encoding: .utf8) == "ULUS10041.ini")
            #expect(try settings() == ["scale": "2", "confirm": "circle"])
            #expect(await session.liveSettings().contains("engine.ppsspp.speed"))
            try await session.send(.setting("engine.ppsspp.speed", .int(200)))
            #expect(try settings() == ["scale": "2", "confirm": "circle", "speed": "200"])
            await #expect(throws: Reason.self) { try await session.send(.setting("engine.ppsspp.confirm", .string("cross"))) }
            try await session.send(.stop)
        }
        _ = try await game.play(game.plan("frame exit:0"), on: runtime)
        #expect(!FileManager.default.fileExists(atPath: stick.appendingPathComponent("Cheats").path))
        #expect(FileManager.default.fileExists(atPath: cheats.appendingPathComponent("ULUS10041.ini").path))
    }

    @Test func aPatchIsTheEnginesToApplyAndOneThatDoesNotFitIsNotTheBuildsFault() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        let mod = game.root.appendingPathComponent("Spanish", isDirectory: true), runtime = game.runtime()
        try FileManager.default.createDirectory(at: mod, withIntermediateDirectories: true)
        try Data("patch".utf8).write(to: mod.appendingPathComponent("a.ppf"))
        func config() throws -> PSPApp.Config { try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8)) }
        var plan = try game.plan("frame exit:0")
        plan.overlays = [LaunchOverlay(entry: "spanish", role: .gameFiles, location: mod)]
        _ = try await game.play(plan, on: runtime)
        #expect(try String(contentsOfFile: #require(config().patch), encoding: .utf8) == "patch")
        let made = game.home.patched.appendingPathComponent("game.iso")
        #expect(try config().patched == made.path)
        #expect(!FileManager.default.fileExists(atPath: game.home.title.appendingPathComponent("textures").path))
        try FileManager.default.createDirectory(at: game.home.patched, withIntermediateDirectories: true)
        try Data("disc".utf8).write(to: made)

        plan = try game.plan("unfit")
        plan.overlays = [LaunchOverlay(entry: "spanish", role: .gameFiles, location: mod)]
        let outcome = try await game.play(plan, on: runtime).outcome
        #expect(outcome == .launchFailed(Reason.modDoesNotFit))
        #expect(outcome?.failedToRun == false)

        _ = try await game.play(game.plan("frame exit:0"), on: runtime)
        #expect(try config().patch == nil)
        #expect(!FileManager.default.fileExists(atPath: made.path))
    }

    @Test func aGameFindsTheSavesOfOtherPSPGames() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        game.saves.shelf.withLock { shelf in
            shelf.others = [
                "PSP-ULUS10001": ["ULUS10001END": "first", "ULUS10002END": "changed by another"],
                "PSP-ULUS10002": ["ULUS10002END": "second"],
                "0100000000001000": ["ULUS10003END": "not a PSP game's"],
            ]
        }
        let runtime = game.runtime()
        _ = try await game.play(game.plan("frame save:mine exit:0"), on: runtime)
        let config = try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8))
        let stick = URL(fileURLWithPath: try #require(config.others)).appendingPathComponent(PSPSaves.stick)
        #expect(try FileManager.default.contentsOfDirectory(atPath: stick.path).sorted() == ["ULUS10001END", "ULUS10002END"])
        #expect(ShelfOfSaves.text(in: stick.appendingPathComponent("ULUS10002END")) == "second")
        #expect(game.saves.here == [mine: "mine"])
        game.saves.shelf.withLock { $0.others = [:] }
        _ = try await game.play(game.plan("frame exit:0"), on: runtime)
        #expect(try Wire.decode(PSPApp.Config.self, from: Data(#require(game.read("config")).utf8)).others == nil)
    }

    @Test func theMemoryStickShowsTheUpdateAndAddOnsBesideTheGamesOwnFiles() throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        func write(_ text: String, _ file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let install = game.build.folder, memory = game.root.appendingPathComponent("stick", isDirectory: true)
        let home = PSPHome(title: game.root.appendingPathComponent("PSP-ULUS10041", isDirectory: true))
        let folder = memory.appendingPathComponent("PSP/GAME/ULUS10041", isDirectory: true)
        try write("first", install.appendingPathComponent("addons/0/data/a.bin"))
        try write("second", install.appendingPathComponent("addons/1/data/a.bin"))
        try write("patch", install.appendingPathComponent("update/PBOOT.PBP"))
        try write("mine", folder.appendingPathComponent("data/own.bin"))
        func seen(_ path: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8) }
        for _ in 0 ..< 2 {
            try home.plug(install, into: memory)
            #expect(seen("PBOOT.PBP") == "patch" && seen("data/a.bin") == "second" && seen("data/own.bin") == "mine")
        }
        try FileManager.default.removeItem(at: install.appendingPathComponent("update"))
        try FileManager.default.removeItem(at: install.appendingPathComponent("addons"))
        try home.plug(install, into: memory)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted() == ["data", "data/own.bin"])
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
