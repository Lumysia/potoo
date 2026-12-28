@testable import EngineStandIns
import Foundation
import PotooInterface
import Testing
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
        #expect(environment.contains("DM_NETWORK=off"))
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

    @Test func inProcessGamesEndAtTheirEndLine() async throws {
        struct InProcess: GameStarter {
            let runsInThisProcess = true
            func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
                try await ChildProcessStarter().start(layout, environment: environment, alive: .nullDevice, overlayRequested: overlayRequested) { _ in }
            }
        }
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let runtime = NxnativeStandIn.runtime(at: game.root, starter: InProcess())
        let began = ContinuousClock.now
        let session = try await runtime.start(game.plan("frame end:gpu_lost sleep:3 exit:70"))
        var events: [EngineEvent] = []
        for await event in session.events() { events.append(event) }
        #expect(events.last?.outcome == .gpuReclaimed)
        #expect(ContinuousClock.now - began < .seconds(2))
        #expect(await runtime.unsettledSessions().map(\.session) == [session.id], "a finished game leaves no lock behind in this process")
        try await session.send(.stop)
    }

    @Test func aCloudThatChangedSinceTheCheckRefusesTheStart() async throws {
        let calls = DataFileHash(cloudVersion: SaveVersion(digest: "newer", modified: Date()))
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let runtime = NxnativeRuntime(places: NxnativePlaces(root: game.root.appendingPathComponent("engine", isDirectory: true), caches: game.root.appendingPathComponent("caches", isDirectory: true)), signer: .plain, starter: ChildProcessStarter(), heartbeat: .milliseconds(50), saves: calls)
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [.primary: "person-1"], device: nil)
        let stale = try game.plan("frame exit:0", saves: SavePlan(starts: [.player(.primary): SaveStart(choice: .cloud, against: "older")], cloud: cloud))
        await #expect(throws: Reason.cloudChanged) { try await runtime.start(stale) }
        #expect(await runtime.unsettledSessions().isEmpty)
        let current = try game.plan("frame exit:0", saves: SavePlan(starts: [.player(.primary): SaveStart(choice: .cloud, against: "newer")], cloud: cloud))
        let session = try await runtime.start(current)
        for await _ in session.events() {}
        #expect(await runtime.unsettledSessions().map(\.buildRequest) == ["request-1"])
    }

    @Test(arguments: [Set([SaveKind.player]), [.device], [.player, .device]])
    func theEngineIsOnlyGivenTheFolderOfTheSavesItSends(_ kinds: Set<SaveKind>) async throws {
        let calls = DataFileHash(cloudVersion: SaveVersion(digest: "d1", modified: Date()))
        let game = try NxnativeStandIn()
        defer { game.remove() }
        try game.keep(kinds)
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: calls)
        let folder = game.root.appendingPathComponent("cloud", isDirectory: true), owned = folder.appendingPathComponent("owned", isDirectory: true)
        let cloud = SaveCloudPlace(folder: folder, people: [.primary: "person-1"], device: SaveCloudPlace.Device(owner: "person-1", folder: owned))
        let starts = Dictionary(uniqueKeysWithValues: kinds.map { (SavePart($0, of: .primary), SaveStart(choice: .cloud, against: "d1")) })
        let session = try await runtime.start(game.plan("frame exit:0", saves: SavePlan(starts: starts, cloud: cloud)))
        for await _ in session.events() {}
        let environment = try game.launchEnvironment(session.id).split(separator: "\n").map(String.init)
        #expect(environment.contains("DM_SAVE_SYNC=\((kinds == [.device] ? owned : folder).path)"))
        #expect(environment.contains("DM_SAVE_SYNC_DEVICE_CHOICE=\(kinds == [.device] ? "cloud:d1" : "offline")"))
        #expect(environment.contains("DM_SAVE_SYNC_CHOICE=cloud:d1") == kinds.contains(.player))
    }

    @Test func aDeviceSaveNobodyOwnsStaysHere() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        try game.keep([.device])
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [:], device: nil)
        let session = try await game.runtime.start(game.plan("frame exit:0", saves: SavePlan(starts: [:], cloud: cloud)))
        for await _ in session.events() {}
        #expect(try game.launchEnvironment(session.id).contains("DM_SAVE_SYNC=0"))
    }
}
