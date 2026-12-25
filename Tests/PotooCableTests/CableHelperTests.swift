import Foundation
@testable import PotooCable
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing

struct CableHelperTests {
    @Test
    func theHelpersQuestionsAreAnsweredInTheOrderAskedUntilTheHostCloses() async throws {
        let toHost = Pipe()
        let toHelper = Pipe()
        let closed = Flag()
        let files = HostFiles(input: toHelper.fileHandleForReading, output: toHost.fileHandleForWriting) { closed.set() }
        let host = Task {
            for await line in CableLines.lines(from: toHost.fileHandleForReading) {
                _ = CableLines.write(line == "held" ? "/store/held" : "", to: toHelper.fileHandleForWriting)
            }
        }
        async let first = files.stored(Digest(rawValue: "held"))
        async let second = files.stored(Digest(rawValue: "other"))
        async let third = files.stored(Digest(rawValue: "held"))
        let answers = await [first, second, third]
        #expect(answers.map { $0?.path } == ["/store/held", nil, "/store/held"])
        try toHelper.fileHandleForWriting.close()
        try await eventually { closed.isSet }
        #expect(await files.stored(Digest(rawValue: "held")) == nil)
        try toHost.fileHandleForWriting.close()
        await host.value
    }

    @Test
    func aHelperThatCrashesIsStartedAgainAndItsQuestionsAnswered() async throws {
        let record = FileManager.default.temporaryDirectory.appending(path: "cable-helper-\(UUID())")
        defer { try? FileManager.default.removeItem(at: record) }
        let script = #"echo held; read answer; echo "$answer" >> "$0"; kill -s KILL $$"#
        let supervisor = CableSupervisor(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script, record.path],
            pace: .init(first: .milliseconds(10), longest: .milliseconds(40))
        ) { digest in digest.rawValue == "held" ? URL(fileURLWithPath: "/store/held") : nil }
        let running = Task { await supervisor.run() }
        try await eventually { Self.lines(of: record).count >= 3 }
        running.cancel()
        await running.value
        #expect(Self.lines(of: record).allSatisfy { $0 == "/store/held" })
        #expect(await supervisor.runOnce().hasPrefix("signal="))
    }

    @Test
    func cancellingTheHostEndsAHelperThatIsStillRunning() async throws {
        let started = FileManager.default.temporaryDirectory.appending(path: "cable-helper-\(UUID())")
        defer { try? FileManager.default.removeItem(at: started) }
        let supervisor = CableSupervisor(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"echo $$ > "$0"; exec sleep 30"#, started.path]
        ) { _ in nil }
        let running = Task { await supervisor.run() }
        try await eventually { !Self.lines(of: started).isEmpty }
        let pid = try #require(Self.lines(of: started).first.flatMap { pid_t($0) })
        running.cancel()
        await running.value
        #expect(kill(pid, 0) == -1 && errno == ESRCH)
    }

    private static func lines(of file: URL) -> [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
}

private final class Flag: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set() { value.withLock { $0 = true } }
}
