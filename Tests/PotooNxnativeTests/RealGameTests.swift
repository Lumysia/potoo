#if os(macOS)
import Darwin
import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

enum RealGame {
    static let folder = ProcessInfo.processInfo.environment["POTOO_REAL_GAME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-real-game", isDirectory: true)
    static let places = NxnativePlaces(root: root.appendingPathComponent("engine", isDirectory: true), caches: root.appendingPathComponent("caches", isDirectory: true))

    static func plan() -> SessionPlan {
        let artifact = ArtifactManifest(engine: .nxnative, engineCommit: "real", title: "0100000000000000", gameBuild: "real", buildKey: "real", chunks: [])
        return SessionPlan(build: InstalledBuild(request: "real", artifact: artifact, files: [:], folder: folder!), saves: .localOnly)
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

@Suite(.serialized, .enabled(if: RealGame.folder != nil), .timeLimit(.minutes(20))) struct RealGameTests {
    private func run(_ end: (Int32) throws -> Void) async throws -> (SessionOutcome?, Bool) {
        let runtime = NxnativeRuntime(places: RealGame.places, signer: .plain)
        let plan = RealGame.plan()
        let session = try await runtime.start(plan)
        var outcome: SessionOutcome?
        var playable = false
        for await event in session.events() {
            switch event {
            case .playable:
                playable = true
                let folder = SessionFolder(url: RealGame.places.sessions.appendingPathComponent(plan.id.rawValue, isDirectory: true))
                try end(try #require(folder.readProcessID()))
            case .ended(let ended, _):
                outcome = ended
            default:
                break
            }
        }
        let restarted = NxnativeRuntime(places: RealGame.places, signer: .plain)
        let unsettled = await restarted.unsettledSessions()
        #expect(unsettled.map(\.session) == [plan.id])
        await restarted.forget(plan.id)
        #expect(await restarted.unsettledSessions().isEmpty)
        return (outcome, playable)
    }

    @Test func aQuitSettlesOnceAsAnExit() async throws {
        let (outcome, playable) = try await run { launcher in kill(launcher, SIGTERM) }
        #expect(playable)
        #expect(outcome == .exited)
    }

    @Test func aCrashSettlesOnceAndTheAppStays() async throws {
        let (outcome, playable) = try await run { launcher in kill(try RealGame.host(of: launcher), SIGSEGV) }
        #expect(playable)
        guard case .crashed = outcome else {
            Issue.record("a crash after the first frame should be a crash: \(String(describing: outcome))")
            return
        }
    }

    @Test func aKillSettlesOnceAsKilled() async throws {
        let (outcome, playable) = try await run { launcher in kill(try RealGame.host(of: launcher), SIGKILL) }
        #expect(playable)
        #expect(outcome == .killed)
    }
}
#endif
