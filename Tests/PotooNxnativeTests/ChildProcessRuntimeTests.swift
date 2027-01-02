@testable import EngineStandIns
import Foundation
@testable import PotooICloud
import PotooInterface
import PotooSaveSync
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite(.serialized, .timeLimit(.minutes(1))) struct ChildProcessRuntimeTests {
    @Test func theGameIsToldHowToRun() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        var plan = try game.plan("frame exit:0")
        plan.settings = [LauncherSettings.id(of: "DM_FPS_TARGET"): .string("30"), LauncherSettings.id(of: "DM_FPS_HOLD"): .bool(false), LauncherSettings.id(of: "DM_NETWORK"): .bool(true)]
        _ = try await game.play(plan, on: game.runtime)
        let environment = try game.launchEnvironment(plan.id)
        #expect(environment.contains("DM_LAUNCHER=0"))
        #expect(environment.contains("DM_SAVED_CHOICES=0"))
        #expect(environment.contains("DM_SAVE_FIRST_FRAME=1"))
        #expect(environment.contains("DM_SAVE_SYNC=0"))
        #expect(environment.contains("DM_FPS_TARGET=30"))
        #expect(environment.contains("DM_FPS_HOLD=off"))
        #expect(environment.contains("DM_NETWORK=lan"))
        #expect(environment.contains("DM_LAN_TUNNELS=10.0.0.0/8,"))
        #expect(environment.contains("DM_PSO_ARCHIVE=\(game.root.path)/caches/titles/0100000000010000/pso_archive"))
    }

    @Test func eachSessionLogsToItsOwnFileAndOnlyTheNewestStay() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        var sessions: [SessionID] = []
        for _ in 0...NxnativeRuntime.keptLogs {
            sessions.append(try await game.play("frame exit:0").0)
        }
        let logs = game.root.appendingPathComponent("caches/titles/0100000000010000/logs")
        let kept = Set(try FileManager.default.contentsOfDirectory(atPath: logs.path))
        #expect(kept == Set(sessions.dropFirst().map { "\($0.rawValue).log" }))
        #expect(try game.launchEnvironment(sessions[1]).contains("DM_LOG=\(logs.path)/\(sessions[1].rawValue).log"))
    }

    private struct InProcess: GameStarter {
        let runsInThisProcess = true
        var hearing: @Sendable (GameStart) -> Void = { _ in }

        func start(_ start: GameStart, overlayRequested: @escaping @Sendable () -> Void, ended: @escaping @Sendable () -> Void) async throws(Reason) -> any GameControl {
            hearing(start)
            let lock = start.folder.url.appendingPathComponent("child.lock")
            _ = FileManager.default.createFile(atPath: lock.path, contents: nil)
            let game = try PlayedGame.start(GameLaunch(program: start.layout.launcher, environment: LaunchEnvironment.childEnvironment(start.environment, inheriting: ProcessInfo.processInfo.environment)), alive: AliveLock(file: lock)) { _ in }
            return AdoptedGame(pid: game.pid)
        }
    }

    @Test func inProcessGamesEndAtTheirEndLine() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let runtime = NxnativeStandIn.runtime(at: game.root, starter: InProcess(), saves: DataFileHash())
        let began = ContinuousClock.now
        let session = try await runtime.start(game.plan("frame end:gpu_lost sleep:3 exit:70"))
        var events: [EngineEvent] = []
        for await event in session.events() { events.append(event) }
        #expect(events.last?.outcome == .gpuReclaimed)
        #expect(ContinuousClock.now - began < .seconds(2))
        #expect(await runtime.unsettledSessions().map(\.session) == [session.id], "a finished game leaves no lock behind in this process")
        try await session.send(.stop)
    }

    @Test func inProcessGamesHaveTheirSavesSentByTheRuntime() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let calls = SentCopies(), folder = game.root.appendingPathComponent("cloud", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let runtime = NxnativeStandIn.runtime(at: game.root, starter: InProcess(), saves: calls)
        let saves = SavePlan(starts: [:], cloud: SaveCloudPlace(folder: folder, people: [.primary: "ana"], device: nil), history: SaveHistoryStart(device: "phone", peer: nil, entries: [.player(.primary): "before"]))
        let plan = try game.plan("frame save:day2 go:next save:day3 end:quit", saves: saves)
        let events = try await game.play(plan, on: runtime) { event, _ in
            guard event.commit?.number == 1 else { return }
            try await eventually { calls.texts == ["day2"] }
            game.go()
        }
        #expect(events.outcome == .exited)
        #expect(calls.texts == ["day2", "day3"])
        let written = LineageFile.entries(in: try Data(contentsOf: folder.appendingPathComponent("lineage/phone.lineage")), owner: .person("ana"), as: .player(.primary))
        #expect(try written.map(\.digest) == ["day2", "day3"].map(NxnativeStandIn.digest))
        #expect(written.map(\.parents) == [["before"], [written[0].id]])
    }

    @Test func inProcessGamesEndOnlyOnceTheirLastSaveIsSent() async throws {
        let game = try NxnativeStandIn(), calls = SentCopies()
        defer { game.remove() }
        var pace = NxnativeStandIn.pace
        pace.quiet = 3600
        let runtime = NxnativeStandIn.runtime(at: game.root, starter: InProcess(), pace: pace, saves: calls)
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [.primary: "ana"], device: nil)
        _ = try await game.play(game.plan("frame save:day2 end:quit", saves: SavePlan(starts: [:], cloud: cloud)), on: runtime)
        #expect(calls.texts == ["day2"])
    }

    @Test func leavingTheAppSendsASaveWithoutTheWait() async throws {
        let game = try NxnativeStandIn(), calls = SentCopies(), heard = Mutex<GameStart?>(nil)
        defer { game.remove() }
        var pace = NxnativeStandIn.pace
        pace.quiet = 3600
        let starter = InProcess { start in heard.withLock { $0 = start } }
        let runtime = NxnativeStandIn.runtime(at: game.root, starter: starter, pace: pace, saves: calls)
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [.primary: "ana"], device: nil)
        _ = try await game.play(game.plan("frame save:day2 go:next end:quit", saves: SavePlan(starts: [:], cloud: cloud)), on: runtime) { event, _ in
            guard event.commit != nil else { return }
            #expect(calls.texts.isEmpty)
            await heard.withLock { $0 }?.leaving()
            #expect(calls.texts == ["day2"])
            game.go()
        }
        #expect(calls.texts == ["day2"], "it is not sent again at the end")
    }

    @Test func theEngineSendsNoSavesItself() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        try game.keep([.player, .device])
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: DataFileHash(cloudVersion: SaveVersion(digest: "d1", modified: Date())))
        let folder = game.root.appendingPathComponent("cloud", isDirectory: true)
        let cloud = SaveCloudPlace(folder: folder, people: [.primary: "person-1"], device: SaveCloudPlace.Device(owner: "person-1", folder: folder))
        let starts = Dictionary(uniqueKeysWithValues: SaveKind.allCases.map { (SavePart($0, of: .primary), SaveStart(choice: .local, against: "d1")) })
        let session = try await runtime.start(game.plan("frame exit:0", saves: SavePlan(starts: starts, cloud: cloud)))
        for await _ in session.events() {}
        let environment = try game.launchEnvironment(session.id)
        #expect(environment.contains("DM_SAVE_SYNC=0\n"))
        #expect(!environment.contains("_CHOICE="))
        #expect(!environment.contains(folder.path))
    }
}
