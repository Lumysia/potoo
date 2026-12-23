import Foundation
@testable import PotooCable
import PotooInterface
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
        try await until { closed.isSet }
        #expect(await files.stored(Digest(rawValue: "held")) == nil)
        try toHost.fileHandleForWriting.close()
        await host.value
    }

    @Test
    func aHelperThatCrashesIsStartedAgainAndItsQuestionsAnswered() async throws {
        let record = FileManager.default.temporaryDirectory.appending(path: "cable-helper-\(UUID())")
        let script = #"echo held; read answer; echo "$answer" >> "$0"; kill -s KILL $$"#
        let supervisor = CableSupervisor(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script, record.path],
            pace: .init(first: .milliseconds(10), longest: .milliseconds(40))
        ) { digest in digest.rawValue == "held" ? URL(fileURLWithPath: "/store/held") : nil }
        let running = Task { await supervisor.run() }
        try await until { Self.lines(of: record).count >= 3 }
        running.cancel()
        await running.value
        #expect(Self.lines(of: record).allSatisfy { $0 == "/store/held" })
        #expect(await supervisor.runOnce().hasPrefix("signal="))
    }

    @Test
    func cancellingTheHostEndsAHelperThatIsStillRunning() async throws {
        let started = FileManager.default.temporaryDirectory.appending(path: "cable-helper-\(UUID())")
        let supervisor = CableSupervisor(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"echo up > "$0"; exec sleep 30"#, started.path]
        ) { _ in nil }
        let running = Task { await supervisor.run() }
        try await until { FileManager.default.fileExists(atPath: started.path) }
        let clock = ContinuousClock()
        let stop = clock.now
        running.cancel()
        await running.value
        #expect(clock.now - stop < .seconds(5))
    }

    private static func lines(of file: URL) -> [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func until(_ condition: @Sendable () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

private final class Flag: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set() { value.withLock { $0 = true } }
}
