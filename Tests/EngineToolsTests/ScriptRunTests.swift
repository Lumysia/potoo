import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Testing

/// Every line is a step, and one that starts with "!" is why it fails.
private struct Spoken: ScriptProgress {
    private(set) var step = "start"
    private(set) var failure: String?

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        if line.first == "!" { failure = String(line.dropFirst()) }
        step = line
        return ([.note(line)], line)
    }
}

struct ScriptRunTests {
    func failure(of body: String) async throws -> EngineFailure? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "script-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appending(path: "build.sh")
        try Data(body.utf8).write(to: script)
        do {
            _ = try await ScriptRun.run(python: "/bin/sh", arguments: [script.path], in: folder, environment: ToolEnvironment(path: "/usr/bin:/bin"), progress: Spoken(), events: { _ in })
            return nil
        } catch {
            return error
        }
    }

    func ending(of body: String) async throws -> Reason? {
        try await failure(of: body)?.reason
    }

    @Test func aFailureSaysWhereItStoppedAndWhy() async throws {
        let failure = try #require(try await failure(of: "echo extract; echo '!no keys'; exit 2"))
        #expect(failure.reason == Reason.buildFailed.with(["exit": "2", "error": "no keys"]))
        #expect(failure.step == "!no keys")
        #expect(failure.logTail == ["extract", "!no keys"])
    }

    @Test func aScriptStoppedFromOutsideIsCancelledAndOneThatBrokeHasFailed() async throws {
        #expect(try await ending(of: "exit 0") == nil)
        #expect(try await ending(of: "exit 143") == .cancelled)
        #expect(try await ending(of: "kill -TERM $$") == .cancelled)
        #expect(try await ending(of: "kill -INT $$") == .cancelled)
        #expect(try await ending(of: "kill -KILL $$") == Reason.buildFailed.with(["signal": "\(SIGKILL)"]))
        #expect(try await ending(of: "exit 1") == Reason.buildFailed.with(["exit": "1"]))
    }
}
