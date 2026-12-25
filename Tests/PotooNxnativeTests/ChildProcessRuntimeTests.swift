import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

struct FakeGame {
    static let script = """
    #!/bin/sh
    ev() { printf '{"schema":1,"ev":"%s","t":%s,"pid":%s%s}\\n' "$1" "$(date +%s)" "$$" "$2" >> "$DM_EVENTS"; }
    env | grep '^DM_' | sort > "$(dirname "$DM_EVENTS")/launch.env"
    echo started > "$DM_LOG"
    trap 'ev end ",\\"outcome\\":\\"quit\\""; exit 0' TERM
    for step in $(cat "$(dirname "$0")/steps"); do
      case $step in
        start) ev start ',"title_id":"0100000000010000"' ;;
        frame) ev frame ;;
        unhashed:*) set -- $(echo "${step#unhashed:}" | tr ':' ' '); mkdir -p "$DM_SAVE_SNAPSHOTS/$1-$2/save"; echo "$3" > "$DM_SAVE_SNAPSHOTS/$1-$2/save/data.bin"; ev commit ",\\"user\\":$1,\\"n\\":$2" ;;
        commit:*) set -- $(echo "${step#commit:}" | tr ':' ' '); ev commit ",\\"user\\":$1,\\"n\\":$2"; mkdir -p "$DM_SAVE_SNAPSHOTS/$1-$2/save"; echo "$3" > "$DM_SAVE_SNAPSHOTS/$1-$2/save/data.bin"; ev snapshot ",\\"user\\":$1,\\"n\\":$2,\\"hash\\":\\"$3\\",\\"dir\\":\\"$1-$2\\"" ;;
        end:*) ev end ",\\"outcome\\":\\"${step#end:}\\"" ;;
        sleep:*) sleep "${step#sleep:}" ;;
        go) while [ ! -f "$(dirname "$0")/go" ]; do sleep 0.02; done ;;
        wait-term) i=0; while [ $i -lt 200 ]; do sleep 0.05; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        exit:*) exit "${step#exit:}" ;;
      esac
    done
    """

    let root: URL
    let runtime: NxnativeRuntime
    let build: InstalledBuild

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-nxnative-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("installs/lantern", isDirectory: true)
        let layout = GameLayout(folder: folder)
        try FileManager.default.createDirectory(at: layout.launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layout.data.appendingPathComponent("romfs"), withIntermediateDirectories: true)
        try Data(Self.script.utf8).write(to: layout.launcher)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: layout.launcher.path)
        try FileManager.default.createDirectory(at: layout.launcherList.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(LauncherSettingsTests.list.utf8).write(to: layout.launcherList)
        let artifact = ArtifactManifest(engine: .nxnative, engineCommit: "4660126b", title: "0100000000010000", gameBuild: "lantern-1", buildKey: "key", chunks: [])
        build = InstalledBuild(request: "request-1", artifact: artifact, files: [:], folder: folder)
        runtime = Self.runtime(at: root)
    }

    func engine(names name: LaunchEnvironment.Switch) throws {
        try Data("engine \(name.rawValue)\0".utf8).write(to: GameLayout(folder: build.folder).code)
    }

    static func runtime(at root: URL, starter: any GameStarter = ChildProcessStarter(), saves: (any SaveCalls)? = nil) -> NxnativeRuntime {
        NxnativeRuntime(places: NxnativePlaces(root: root.appendingPathComponent("engine", isDirectory: true), caches: root.appendingPathComponent("caches", isDirectory: true), screenshots: root.appendingPathComponent("screenshots", isDirectory: true)), signer: .plain, starter: starter, heartbeat: .milliseconds(50), saves: saves)
    }

    func plan(_ steps: String, saves: SavePlan = .localOnly) -> SessionPlan {
        let tools = GameLayout(folder: build.folder).launcher.deletingLastPathComponent()
        try? FileManager.default.removeItem(at: tools.appendingPathComponent("go"))
        try? Data(steps.utf8).write(to: tools.appendingPathComponent("steps"))
        return SessionPlan(build: build, settings: [LauncherSettings.id(of: "DM_FPS_TARGET"): .string("30"), LauncherSettings.id(of: "DM_FPS_HOLD"): .bool(false), LauncherSettings.id(of: "DM_NETWORK"): .bool(true)], saves: saves, offline: true)
    }

    func play(_ steps: String, saves: SavePlan = .localOnly) async throws -> (SessionID, [EngineEvent]) {
        let plan = plan(steps, saves: saves)
        let session = try await runtime.start(plan)
        let stream = session.events()
        go()
        var events: [EngineEvent] = []
        for await event in stream { events.append(event) }
        return (plan.id, events)
    }

    func go() {
        _ = FileManager.default.createFile(atPath: GameLayout(folder: build.folder).launcher.deletingLastPathComponent().appendingPathComponent("go").path, contents: nil)
    }

    func keep(_ kinds: Set<SaveKind>) throws {
        var control = Data(count: 0x4000)
        if kinds.contains(.player) { control[0x3082] = 1 }
        if kinds.contains(.device) { control[0x3092] = 1 }
        let file = GameLayout(folder: build.folder).control
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try control.write(to: file)
    }

    func launchEnvironment(_ session: SessionID) throws -> String {
        try String(contentsOf: root.appendingPathComponent("engine/sessions/\(session.rawValue)/launch.env"), encoding: .utf8)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

extension EngineEvent {
    var outcome: SessionOutcome? {
        guard case .ended(let outcome, _) = self else { return nil }
        return outcome
    }

    var isPlayable: Bool {
        guard case .playable = self else { return false }
        return true
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct ChildProcessRuntimeTests {
    @Test func aQuitGivesStartedPlayableCommitAndOneEnd() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let (id, events) = try await game.play("start frame go commit:1:1:c0ffee end:quit exit:0")
        #expect(events.count == 4)
        #expect(events.contains { $0.isPlayable })
        #expect(events.contains { if case .saveCommitted(let commit) = $0 { commit.number == 1 && commit.digest == "c0ffee" } else { false } })
        #expect(events.last?.outcome == .exited)
        let environment = try game.launchEnvironment(id)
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
        let game = try FakeGame()
        defer { game.remove() }
        var sessions: [SessionID] = []
        for _ in 0...NxnativeRuntime.keptLogs {
            sessions.append(try await game.play("start frame go end:quit exit:0").0)
        }
        let logs = game.root.appendingPathComponent("caches/titles/0100000000010000/logs")
        let kept = Set(try FileManager.default.contentsOfDirectory(atPath: logs.path))
        #expect(kept == Set(sessions.dropFirst().map { "\($0.rawValue).log" }))
        #expect(try game.launchEnvironment(sessions[1]).contains("DM_LOG=\(logs.path)/\(sessions[1].rawValue).log"))
    }

    @Test func crashesKillsAndEarlyQuitsEachEndOnce() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let cases: [(String, (SessionOutcome?) -> Bool)] = [
            ("start frame end:crash exit:134", { if case .crashed = $0 { true } else { false } }),
            ("start end:crash exit:134", { if case .launchFailed = $0 { true } else { false } }),
            ("start frame kill", { $0 == .killed }),
            ("start end:quit exit:0", { $0 == .exited }),
        ]
        for (steps, expected) in cases {
            let (_, events) = try await game.play(steps)
            #expect(events.filter { $0.outcome != nil }.count == 1, "\(steps)")
            #expect(expected(events.last?.outcome), "\(steps): \(String(describing: events.last))")
        }
    }

    @Test func aStopQuitsTheGame() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start frame wait-term"))
        var events: [EngineEvent] = []
        for await event in session.events() {
            events.append(event)
            if event.isPlayable { try await session.send(.stop) }
        }
        #expect(events.last?.outcome == .exited)
        try await session.send(.stop)
        await #expect(throws: Reason.sessionEnded) { try await session.send(.overlay(.shown(suspendsGame: true))) }
    }

    @Test func aLateSubscriberGetsTheLifecycleReplayed() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start frame commit:1:1:aa end:quit exit:0"))
        for await _ in session.events() {}
        var replayed: [EngineEvent] = []
        for await event in session.events() { replayed.append(event) }
        #expect(replayed.count == 4)
        #expect(replayed.contains { if case .saveCommitted = $0 { true } else { false } })
        #expect(replayed.last?.outcome == .exited)
    }

    @Test func evidenceStaysUntilForgottenAndSettlesOnce() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let (id, _) = try await game.play("start frame end:quit exit:0")
        let restarted = FakeGame.runtime(at: game.root)
        let unsettled = await restarted.unsettledSessions()
        #expect(unsettled.map(\.session) == [id])
        #expect(unsettled.first?.outcome == .exited)
        #expect(unsettled.first?.playable != nil)
        await restarted.forget(id)
        #expect(await restarted.unsettledSessions().isEmpty)
    }

    @Test func aGameThatOutlivesTheAppIsNotSettledWhileItRuns() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start frame sleep:1 end:quit exit:0"))
        for await event in session.events() where event.isPlayable { break }
        let restarted = FakeGame.runtime(at: game.root)
        #expect(await restarted.unsettledSessions().isEmpty)
        #expect(await game.runtime.runningSessions().map(\.evidence.session) == [session.id])
        let adopted = await restarted.runningSessions()
        #expect(adopted.map(\.evidence.session) == [session.id])
        #expect(await restarted.runningSessions().map(\.evidence.session) == [session.id])
        #expect(adopted.first?.evidence.playable != nil)
        var events: [EngineEvent] = []
        for await event in try #require(adopted.first).session.events() { events.append(event) }
        #expect(events.last?.outcome == .exited)
        #expect(await restarted.runningSessions().isEmpty)
        #expect(await restarted.unsettledSessions().map(\.session) == [session.id])
    }

    @Test func commitNumbersKeepGrowingAcrossSessions() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        func numbers(_ events: [EngineEvent]) -> [Int] {
            events.compactMap { if case .saveCommitted(let commit) = $0 { commit.number } else { nil } }
        }
        let (first, one) = try await game.play("start frame go commit:1:1:aa commit:1:2:bb end:quit exit:0")
        let (second, two) = try await game.play("start frame go commit:1:1:cc end:quit exit:0")
        #expect(numbers(one) == [1, 2])
        #expect(numbers(two) == [3])
        await game.runtime.forget(first)
        await game.runtime.forget(second)
        let (_, three) = try await game.play("start frame go commit:1:1:dd end:quit exit:0")
        #expect(numbers(three) == [4])
        #expect(try String(contentsOf: game.root.appendingPathComponent("engine/sessions").appendingPathComponent(try #require(try FileManager.default.contentsOfDirectory(atPath: game.root.appendingPathComponent("engine/sessions").path).first)).appendingPathComponent("launch.env"), encoding: .utf8).contains("DM_DEVICE_UID="))
    }

    @Test func aRunningGamesSaveComesFromItsCommitsSnapshot() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start frame go commit:1:1:aa commit:1:2:bb wait-term"))
        var commits = 0
        let stream = session.events()
        game.go()
        for await event in stream {
            guard case .saveCommitted = event else { continue }
            commits += 1
            if commits == 2 { break }
        }
        let first = game.root.appendingPathComponent("first", isDirectory: true)
        let second = game.root.appendingPathComponent("second", isDirectory: true)
        try await game.runtime.snapshotSave(of: game.build.title, part: .player(.primary), commit: 1, to: first)
        try await game.runtime.snapshotSave(of: game.build.title, part: .player(.primary), commit: 2, to: second)
        #expect(try String(contentsOf: first.appendingPathComponent("save/data.bin"), encoding: .utf8) == "aa\n")
        #expect(try String(contentsOf: second.appendingPathComponent("save/data.bin"), encoding: .utf8) == "bb\n")
        await #expect(throws: Reason.self) { try await game.runtime.snapshotSave(of: game.build.title, part: .player(UserSlot(rawValue: 2)!), commit: 1, to: first) }
        try await session.send(.stop)
        for await _ in session.events() {}
    }

    @Test func inProcessGamesEndAtTheirEndLine() async throws {
        struct InProcess: GameStarter {
            let runsInThisProcess = true
            func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
                try await ChildProcessStarter().start(layout, environment: environment, alive: .nullDevice, overlayRequested: overlayRequested) { _ in }
            }
        }
        let game = try FakeGame()
        defer { game.remove() }
        let runtime = FakeGame.runtime(at: game.root, starter: InProcess())
        let began = ContinuousClock.now
        let session = try await runtime.start(game.plan("start frame end:gpu_lost sleep:3 exit:70"))
        var events: [EngineEvent] = []
        for await event in session.events() { events.append(event) }
        #expect(events.last?.outcome == .gpuReclaimed)
        #expect(ContinuousClock.now - began < .seconds(2))
        #expect(await runtime.unsettledSessions().map(\.session) == [session.id], "a finished game leaves no lock behind in this process")
        try await session.send(.stop)
    }

    @Test func aCloudThatChangedSinceTheCheckRefusesTheStart() async throws {
        let calls = DataFileHash(cloudVersion: SaveVersion(digest: "newer", modified: Date()))
        let game = try FakeGame()
        defer { game.remove() }
        let runtime = NxnativeRuntime(places: NxnativePlaces(root: game.root.appendingPathComponent("engine", isDirectory: true), caches: game.root.appendingPathComponent("caches", isDirectory: true)), signer: .plain, starter: ChildProcessStarter(), heartbeat: .milliseconds(50), saves: calls)
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [.primary: "person-1"], device: nil)
        let stale = game.plan("start frame end:quit exit:0", saves: SavePlan(starts: [.player(.primary): SaveStart(choice: .cloud, against: "older")], cloud: cloud))
        await #expect(throws: Reason.cloudChanged) { try await runtime.start(stale) }
        #expect(await runtime.unsettledSessions().isEmpty)
        let current = game.plan("start frame end:quit exit:0", saves: SavePlan(starts: [.player(.primary): SaveStart(choice: .cloud, against: "newer")], cloud: cloud))
        let session = try await runtime.start(current)
        for await _ in session.events() {}
        #expect(await runtime.unsettledSessions().map(\.buildRequest) == ["request-1"])
    }

    @Test(arguments: [Set([SaveKind.player]), [.device], [.player, .device]])
    func theEngineIsOnlyGivenTheFolderOfTheSavesItSends(_ kinds: Set<SaveKind>) async throws {
        let calls = DataFileHash(cloudVersion: SaveVersion(digest: "d1", modified: Date()))
        let game = try FakeGame()
        defer { game.remove() }
        try game.keep(kinds)
        let runtime = FakeGame.runtime(at: game.root, saves: calls)
        let folder = game.root.appendingPathComponent("cloud", isDirectory: true), owned = folder.appendingPathComponent("owned", isDirectory: true)
        let cloud = SaveCloudPlace(folder: folder, people: [.primary: "person-1"], device: SaveCloudPlace.Device(owner: "person-1", folder: owned))
        let starts = Dictionary(uniqueKeysWithValues: kinds.map { (SavePart($0, of: .primary), SaveStart(choice: .cloud, against: "d1")) })
        let session = try await runtime.start(game.plan("start frame end:quit exit:0", saves: SavePlan(starts: starts, cloud: cloud)))
        for await _ in session.events() {}
        let environment = try game.launchEnvironment(session.id).split(separator: "\n").map(String.init)
        #expect(environment.contains("DM_SAVE_SYNC=\((kinds == [.device] ? owned : folder).path)"))
        #expect(environment.contains("DM_SAVE_SYNC_DEVICE_CHOICE=\(kinds == [.device] ? "cloud:d1" : "offline")"))
        #expect(environment.contains("DM_SAVE_SYNC_CHOICE=cloud:d1") == kinds.contains(.player))
    }

    @Test func aDeviceSaveNobodyOwnsStaysHere() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        try game.keep([.device])
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [:], device: nil)
        let session = try await game.runtime.start(game.plan("start frame end:quit exit:0", saves: SavePlan(starts: [:], cloud: cloud)))
        for await _ in session.events() {}
        #expect(try game.launchEnvironment(session.id).contains("DM_SAVE_SYNC=0"))
    }

    @Test func aGamesCacheIsMeasuredAndClearedButNotWhileItRuns() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let cache = game.root.appendingPathComponent("caches/titles/\(game.build.title.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: cache.appendingPathComponent("pso_archive"), withIntermediateDirectories: true)
        try Data(count: 1000).write(to: cache.appendingPathComponent("pso_archive/00001-1.mtl4a"))
        try Data(count: 24).write(to: cache.appendingPathComponent("other.bin"))
        #expect(await game.runtime.cacheBytes(of: game.build.title) == 1024)
        let session = try await game.runtime.start(game.plan("start wait-term"))
        for await event in session.events() {
            if case .started = event { break }
        }
        await #expect(throws: Reason.busy) { try await game.runtime.clearCache(of: game.build.title) }
        try await session.send(.stop)
        for await _ in session.events() {}
        try await game.runtime.clearCache(of: game.build.title)
        #expect(await game.runtime.cacheBytes(of: game.build.title) == 0)
    }

    @Test func oneGameAtATime() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start wait-term"))
        for await event in session.events() {
            if case .started = event { break }
        }
        await #expect(throws: Reason.busy) { try await game.runtime.start(game.plan("start exit:0")) }
        try await session.send(.stop)
        for await _ in session.events() {}
    }
}
