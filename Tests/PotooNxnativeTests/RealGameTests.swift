#if os(macOS)
import Darwin
import EngineStandIns
import Foundation
import PotooICloud
import PotooInterface
import PotooSaveSync
import PotooTestSupport
import Testing
@testable import PotooKeeping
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
    let kept: KeptStarter
    var keys: String?

    func start(_ start: GameStart, overlayRequested: @escaping @Sendable () -> Void, ended: @escaping @Sendable () -> Void) async throws(Reason) -> any GameControl {
        var quiet = start
        quiet.environment.merge(["DM_WINDOW": "0", "DM_AUDIO": "0", "DM_FS": "1"]) { $1 }
        quiet.environment["DM_KEYS"] = keys
        return try await kept.start(quiet, overlayRequested: overlayRequested, ended: ended)
    }
}

private struct Device {
    struct Play {
        var evidence: SessionEvidence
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
    let places: EngineFolders
    private let keeper: KeeperProgram

    init(_ name: String, in root: URL, build: InstalledBuild) {
        self.build = build
        let root = root.appendingPathComponent(name, isDirectory: true)
        places = NxnativeStandIn.places(in: root)
        keeper = .standIn(in: root)
    }

    func runtime(keys: String? = nil) -> NxnativeRuntime {
        NxnativeRuntime(saves: KeptSaves(places: places), starter: QuietStarter(kept: KeptStarter(keeper: keeper), keys: keys))
    }

    /// The app is gone from the first frame on, and comes back when the game has ended.
    func play(_ saves: SavePlan, keys: String? = nil, overlays: [LaunchOverlay] = [], for time: Duration, until isDone: () async throws -> Bool = { false }, end: (Int32) throws -> Void) async throws -> Play {
        let plan = SessionPlan(build: build, saves: saves, overlays: overlays, offline: true), clock = ContinuousClock()
        let folder = SessionFolder(url: places.sessions.appendingPathComponent(plan.id.rawValue, isDirectory: true))
        var runtime: NxnativeRuntime? = self.runtime(keys: keys)
        weak let gone = runtime
        for await event in try #require(try await runtime?.start(plan)).events() where event.isPlayable { break }
        runtime = nil
        try await eventually { gone == nil }
        let shown = clock.now
        while folder.isAlive, clock.now - shown < time, try await !isDone() { try await Task.sleep(for: .milliseconds(200)) }
        let lasted = clock.now - shown
        try end(try #require(folder.readProcessID()))
        try await eventually { !folder.isAlive }

        let again = self.runtime()
        let evidence = try #require(await again.unsettledSessions().first)
        #expect(evidence.session == plan.id)
        await again.forget(plan.id)
        #expect(await again.unsettledSessions().isEmpty)
        let log = places.logs(of: plan.build.title).appendingPathComponent("\(plan.id.rawValue).log")
        return Play(evidence: evidence, lasted: lasted, log: String(decoding: try Data(contentsOf: log), as: UTF8.self))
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

    @Test func aGamePlayedWhileTheAppIsClosedGoesOnElsewhere() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("cloud", isDirectory: true)
        let cloud = SaveCloudPlace(folder: folder, people: [.primary: "ana"], device: nil), mine = SavePart.player(.primary)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let build = try game.build(), first = Device("first", in: root, build: build), second = Device("second", in: root, build: build)

        let mod = LaunchOverlay(entry: "mod", role: .gameFiles, location: game.mod), store = first.runtime(), title = build.artifact.title
        let history = SaveHistoryStart(device: "first", peer: nil, entries: [:])
        let played = try await first.play(SavePlan(starts: [mine: SaveStart(choice: .local)], cloud: cloud, history: history), keys: game.keys, overlays: [mod], for: game.patience) {
            try await store.saveReport(of: title, part: mine, cloud: cloud).cloud != nil
        } end: { kill($0, SIGTERM) }
        #expect(played.evidence.outcome == .exited)
        let modded = Set(try FileManager.default.subpathsOfDirectory(atPath: game.mod.path).map { Substring($0) })
        #expect(!played.looseFiles.isDisjoint(with: modded), "the game reads the mod's file in place of its own")
        let kept = try #require(played.evidence.commits.last { $0.part == mine }).digest
        let report = try await store.saveReport(of: title, part: mine, cloud: cloud)
        #expect(report.local?.digest == kept)
        #expect(report.cloud?.digest == kept)
        let written = try Data(contentsOf: folder.appendingPathComponent("lineage/first.lineage"))
        #expect(LineageFile.entries(in: written, owner: .person("ana"), as: mine).map(\.digest) == played.evidence.commits.map(\.digest))

        let idle = try await second.play(SavePlan(starts: [mine: SaveStart(choice: .cloud, against: kept)], cloud: cloud), for: played.lasted) { kill(try Device.host(of: $0), SIGKILL) }
        #expect(idle.evidence.outcome == .killed)
        let save = second.places.title(title).appendingPathComponent("save", isDirectory: true)
        #expect(StartCopies.find(beside: save, hash: kept.rawValue) != nil, "the second device starts from the first one's save")
        #expect(idle.looseFiles.isDisjoint(with: modded))
        #expect(!played.ownFiles.subtracting(idle.ownFiles).subtracting(modded).isEmpty, "the buttons take the game past where it stays without them")
    }

    @Test func aCrashAfterTheFirstFrameIsACrash() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let play = try await Device("first", in: root, build: game.build()).play(.localOnly, for: .zero) { kill(try Device.host(of: $0), SIGSEGV) }
        guard case .crashed = play.evidence.outcome else {
            Issue.record("\(String(describing: play.evidence.outcome))")
            return
        }
    }
}
#endif
