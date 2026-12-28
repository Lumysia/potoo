#if os(macOS)
import Darwin
import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

/// A placed game, a script of `DM_KEYS` steps and a mod folder with an unchanged copy of files the
/// game opens. It runs without a window or sound, away from the player's own games and saves.
struct RealGame {
    static let given = RealGame(ProcessInfo.processInfo.environment)

    var folder: URL
    var keys: String
    var mod: URL
    var patience: Duration

    init?(_ environment: [String: String]) {
        guard let folder = environment["POTOO_REAL_GAME"], let keys = environment["POTOO_REAL_GAME_KEYS"], let mod = environment["POTOO_REAL_GAME_MOD"] else { return nil }
        self.folder = URL(fileURLWithPath: folder, isDirectory: true)
        self.keys = keys
        self.mod = URL(fileURLWithPath: mod, isDirectory: true)
        patience = .seconds(environment["POTOO_REAL_GAME_SECONDS"].flatMap(Int.init) ?? 120)
    }

    func build() throws -> InstalledBuild {
        struct Named: Decodable { var game: TitleID }
        let named = try JSONDecoder().decode(Named.self, from: Data(contentsOf: GameLayout(folder: folder).launcherList))
        return InstalledBuild(request: "real", artifact: ArtifactManifest(engine: .nxnative, engineCommit: "real", title: named.game, gameBuild: "real", buildKey: "real", chunks: []), files: [:], folder: folder)
    }
}

private struct QuietStarter: GameStarter {
    let runsInThisProcess = false
    var keys: String?

    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
        var quiet = environment.merging(["DM_WINDOW": "0", "DM_AUDIO": "0", "DM_FS": "1"]) { $1 }
        quiet["DM_KEYS"] = keys
        return try await ChildProcessStarter().start(layout, environment: quiet, alive: alive, overlayRequested: overlayRequested, exited: exited)
    }
}

private struct Device {
    struct Play {
        var events: [EngineEvent]
        var lasted: Duration
        var log: String

        var ownFiles: Set<Substring> { opened("→ image entry") }
        var looseFiles: Set<Substring> { opened("→ fd") }

        private func opened(_ kind: String) -> Set<Substring> {
            Set(log.split(separator: "\n").compactMap { line in
                guard line.contains("fs open ["), line.contains(kind), let start = line.range(of: ":/"), let end = line.range(of: " mode=") else { return nil }
                return line[start.upperBound..<end.lowerBound]
            })
        }
    }

    let build: InstalledBuild
    let places: NxnativePlaces

    init(_ name: String, in root: URL, build: InstalledBuild) {
        self.build = build
        places = NxnativeStandIn.places(in: root.appendingPathComponent(name, isDirectory: true))
    }

    func runtime(keys: String? = nil) -> NxnativeRuntime {
        NxnativeRuntime(places: places, signer: .plain, starter: QuietStarter(keys: keys), heartbeat: .seconds(60))
    }

    func play(_ saves: SavePlan, keys: String? = nil, for time: Duration, stopsAtSave: Bool = false, overlays: [LaunchOverlay] = [], end: @escaping @Sendable (Int32) throws -> Void) async throws -> Play {
        let plan = SessionPlan(build: build, saves: saves, overlays: overlays, offline: true), runtime = self.runtime(keys: keys)
        let folder = SessionFolder(url: places.sessions.appendingPathComponent(plan.id.rawValue, isDirectory: true)), clock = ContinuousClock()
        let session = try await runtime.start(plan)
        var events: [EngineEvent] = [], shown = clock.now, lasted = Duration.zero, limit: Task<Void, any Error>?
        defer { limit?.cancel() }
        for await event in session.events() {
            events.append(event)
            if event.isPlayable {
                shown = clock.now
                limit = Task {
                    try await Task.sleep(for: time)
                    try end(try #require(folder.readProcessID()))
                }
            }
            if stopsAtSave, event.commit != nil, events.isPlayable, lasted == .zero {
                lasted = clock.now - shown
                limit?.cancel()
                try end(try #require(folder.readProcessID()))
            }
        }
        withExtendedLifetime(runtime) {}
        let restarted = self.runtime()
        #expect(await restarted.unsettledSessions().map(\.session) == [plan.id])
        await restarted.forget(plan.id)
        #expect(await restarted.unsettledSessions().isEmpty)
        let log = places.logs(of: plan.build.title).appendingPathComponent("\(plan.id.rawValue).log")
        return Play(events: events, lasted: lasted, log: String(decoding: try Data(contentsOf: log), as: UTF8.self))
    }

    static func host(of launcher: Int32) throws -> Int32 {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-P", String(launcher)]
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return try #require(text.split(separator: "\n").first.flatMap { Int32($0) })
    }
}

@Suite(.serialized, .enabled(if: RealGame.given != nil), .timeLimit(.minutes(5))) struct RealGameTests {
    let game: RealGame
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-real-game-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        game = try #require(RealGame.given)
    }

    @Test func buttonsAModAndASaveReachTheGameAndItGoesOnElsewhere() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let cloud = SaveCloudPlace(folder: root.appendingPathComponent("cloud", isDirectory: true), people: [.primary: "ana"], device: nil), mine = SavePart.player(.primary)
        try FileManager.default.createDirectory(at: cloud.folder, withIntermediateDirectories: true)
        let build = try game.build(), first = Device("first", in: root, build: build), second = Device("second", in: root, build: build)

        let mod = LaunchOverlay(entry: "mod", role: .gameFiles, location: game.mod)
        let played = try await first.play(SavePlan(starts: [mine: SaveStart(choice: .local)], cloud: cloud), keys: game.keys, for: game.patience, stopsAtSave: true, overlays: [mod]) { kill($0, SIGTERM) }
        #expect(played.events.outcome == .exited)
        let modded = Set(try FileManager.default.subpathsOfDirectory(atPath: game.mod.path).map { Substring($0) })
        #expect(!played.looseFiles.isDisjoint(with: modded), "the game reads the mod's file in place of its own")
        let kept = try #require(played.events.commits.last { $0.part == mine }).digest
        let report = try await first.runtime().saveReport(of: build.artifact.title, part: mine, cloud: cloud)
        #expect(report.local?.digest == kept)
        #expect(report.cloud?.digest == kept)

        let idle = try await second.play(SavePlan(starts: [mine: SaveStart(choice: .cloud, against: kept)], cloud: cloud), for: played.lasted) { kill(try Device.host(of: $0), SIGKILL) }
        #expect(idle.events.outcome == .killed)
        let save = second.places.title(build.artifact.title).appendingPathComponent("save", isDirectory: true)
        #expect(StartCopies.find(beside: save, hash: kept.rawValue) != nil, "the second device starts from the first one's save")
        #expect(idle.looseFiles.isDisjoint(with: modded))
        #expect(!played.ownFiles.subtracting(idle.ownFiles).subtracting(modded).isEmpty, "the buttons take the game past where it stays without them")
    }

    @Test func aCrashAfterTheFirstFrameIsACrash() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let play = try await Device("first", in: root, build: game.build()).play(.localOnly, for: .zero) { kill(try Device.host(of: $0), SIGSEGV) }
        guard case .crashed = play.events.outcome else {
            Issue.record("\(String(describing: play.events.outcome))")
            return
        }
    }
}
#endif
