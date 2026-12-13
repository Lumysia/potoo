import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

struct FakeGame {
    static let script = """
    #!/bin/sh
    ev() { printf '{"schema":1,"ev":"%s","t":%s,"pid":%s%s}\\n' "$1" "$(date +%s)" "$$" "$2" >> "$DM_EVENTS"; }
    env | grep '^DM_' | sort > "$(dirname "$DM_EVENTS")/launch.env"
    trap 'ev end ",\\"outcome\\":\\"quit\\""; exit 0' TERM
    for step in $(cat "$(dirname "$0")/steps"); do
      case $step in
        start) ev start ',"title_id":"0100000000010000"' ;;
        frame) ev frame ;;
        commit:*) set -- $(echo "${step#commit:}" | tr ':' ' '); ev commit ",\\"user\\":$1,\\"n\\":$2"; mkdir -p "$DM_SAVE_SNAPSHOTS/$1-$2"; echo "$3" > "$DM_SAVE_SNAPSHOTS/$1-$2/data.bin"; ev snapshot ",\\"user\\":$1,\\"n\\":$2,\\"hash\\":\\"$3\\",\\"dir\\":\\"$1-$2\\"" ;;
        end:*) ev end ",\\"outcome\\":\\"${step#end:}\\"" ;;
        sleep:*) sleep "${step#sleep:}" ;;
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

    static func runtime(at root: URL, starter: any GameStarter = ChildProcessStarter()) -> NxnativeRuntime {
        NxnativeRuntime(places: NxnativePlaces(root: root.appendingPathComponent("engine", isDirectory: true)), starter: starter, heartbeat: .milliseconds(50))
    }

    func plan(_ steps: String, saves: SavePlan = .localOnly) -> SessionPlan {
        try? Data(steps.utf8).write(to: GameLayout(folder: build.folder).launcher.deletingLastPathComponent().appendingPathComponent("steps"))
        return SessionPlan(build: build, settings: [LauncherSettings.id(of: "DM_FPS_TARGET"): .string("30"), LauncherSettings.id(of: "DM_FPS_HOLD"): .bool(false)], saves: saves)
    }

    func play(_ steps: String, saves: SavePlan = .localOnly) async throws -> (SessionID, [EngineEvent]) {
        let plan = plan(steps, saves: saves)
        let session = try await runtime.start(plan)
        var events: [EngineEvent] = []
        for await event in session.events() { events.append(event) }
        return (plan.id, events)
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
        let (id, events) = try await game.play("start frame commit:1:1:c0ffee end:quit exit:0")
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
        await #expect(throws: Reason.sessionEnded) { try await session.send(.overlay(capturesInput: true)) }
    }

    @Test func aLateSubscriberGetsTheLifecycleReplayed() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start frame commit:1:1:aa end:quit exit:0"))
        for await _ in session.events() {}
        var replayed: [EngineEvent] = []
        for await event in session.events() { replayed.append(event) }
        #expect(replayed.count == 3)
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
        for await _ in session.events() {}
        #expect(await restarted.unsettledSessions().map(\.session) == [session.id])
    }

    @Test func aRunningGamesSaveComesFromItsLatestSnapshot() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start frame commit:1:1:aa commit:1:2:bb wait-term"))
        var commits = 0
        for await event in session.events() {
            guard case .saveCommitted = event else { continue }
            commits += 1
            if commits == 2 { break }
        }
        let target = game.root.appendingPathComponent("copy", isDirectory: true)
        try await game.runtime.snapshotSave(of: game.build.title, slot: .primary, to: target)
        #expect(try String(contentsOf: target.appendingPathComponent("save/data.bin"), encoding: .utf8) == "bb\n")
        await #expect(throws: Reason.busy) { try await game.runtime.snapshotSave(of: game.build.title, slot: UserSlot(rawValue: 2)!, to: target) }
        try await session.send(.stop)
        for await _ in session.events() {}
    }

    @Test func inProcessGamesEndAtTheirEndLine() async throws {
        struct InProcess: GameStarter {
            let endsWithEndLine = true
            func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
                try await ChildProcessStarter().start(layout, environment: environment, alive: alive) { _ in }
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
        try await session.send(.stop)
    }

    @Test func oneGameAtATime() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let session = try await game.runtime.start(game.plan("start wait-term"))
        await #expect(throws: Reason.busy) { try await game.runtime.start(game.plan("start exit:0")) }
        try await session.send(.stop)
        for await _ in session.events() {}
    }
}
