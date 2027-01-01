import EngineReleases
@testable import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1))) struct NetworkStepTests {
    private static let hasty = NetworkStep.Patience(silence: .milliseconds(600), look: .milliseconds(50), pauses: [.milliseconds(10), .milliseconds(10)])
    private static let environment = ToolEnvironment(path: "/usr/bin:/bin")

    private final class Counter: Sendable {
        let value = Mutex<Int64>(0)
        func add(_ amount: Int64) { value.withLock { $0 += amount } }
    }

    private static func inFolder(_ work: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "network-step-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await NetworkStep.$patience.withValue(hasty) { try await work(folder) }
    }

    @Test func aTransferThatWentSilentIsEndedAndTriedAgain() async throws {
        try await Self.inFolder { folder in
            let script = "echo try >> \(folder.path)/tries; echo part >> \(folder.path)/file; exec sleep 50"
            let error = await #expect(throws: Reason.self) { try await NetworkStep(writes: [folder]).run("/bin/sh", ["-c", script], environment: Self.environment) }
            #expect(error?.code == Reason.offline.code && error?.details["error"]?.isEmpty == false)
            let tries = try String(contentsOf: folder.appending(path: "tries"), encoding: .utf8).split(separator: "\n")
            #expect(tries.count == 3)
        }
    }

    @Test func aSlowTransferIsLeftAloneAndSaysWhatArrived() async throws {
        try await Self.inFolder { folder in
            let counter = Counter()
            try await EngineFetch.$report.withValue({ counter.add($0) }) {
                _ = try await NetworkStep(writes: [folder]).run("/bin/sh", ["-c", "for i in 1 2 3 4 5; do printf 12345 >> \(folder.path)/file; sleep 0.3; done"], environment: Self.environment)
            }
            #expect(counter.value.withLock { $0 } == 25)
            try await EngineFetch.$report.withValue({ counter.add($0) }) {
                _ = try await NetworkStep(writes: [folder]).run("/bin/sh", ["-c", "printf 12345 >> \(folder.path)/file"], environment: Self.environment)
            }
            #expect(counter.value.withLock { $0 } == 30, "also what came between the last look and the end")
        }
    }

    @Test func aFailureKeepsTheProgramsOwnWords() async throws {
        try await Self.inFolder { folder in
            let error = await #expect(throws: Reason.self) { try await NetworkStep(writes: [folder]).run("/bin/sh", ["-c", "echo no route >&2; exit 7"], environment: Self.environment) }
            #expect(error?.details["error"]?.contains("no route") == true)
        }
    }

    @Test func aDownloadGoesOnFromWhatIsThere() async throws {
        try await Self.inFolder { folder in
            let whole = folder.appending(path: "whole"), part = folder.appending(path: "part"), bytes = Data((0..<50_000).map { UInt8($0 % 251) })
            try bytes.write(to: whole)
            let download = Download(url: whole.absoluteString, sha256: .sha256(of: bytes))
            try bytes.prefix(20_000).write(to: part)
            let before = try FileManager.default.attributesOfItem(atPath: part.path)[.systemFileNumber] as? NSNumber
            try await download.fetch(to: part, environment: Self.environment)
            #expect(try Data(contentsOf: part) == bytes)
            #expect(try FileManager.default.attributesOfItem(atPath: part.path)[.systemFileNumber] as? NSNumber == before)
            try Data("else".utf8).write(to: part)
            await #expect(throws: Reason.damagedFile.with(["file": "whole"])) { try await download.fetch(to: part, environment: Self.environment) }
            try await download.fetch(to: part, environment: Self.environment)
            #expect(try Data(contentsOf: part) == bytes)
        }
    }
}
