import Foundation
@testable import NXNativeBuild
import PotooBuildHost
import PotooInterface
import Testing

struct NSPScriptTests {
    func ending(of body: String) async throws -> Reason? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nsp-script-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appending(path: "build.sh")
        try Data(body.utf8).write(to: script)
        do {
            _ = try await NSPScript.run(python: "/bin/sh", script: script, arguments: [], in: folder, environment: ToolEnvironment(path: "/usr/bin:/bin"), events: { _ in })
            return nil
        } catch {
            return error.reason
        }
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
