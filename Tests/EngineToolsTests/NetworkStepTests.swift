import EngineReleases
@testable import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1))) struct NetworkStepTests {
    private static let silence = Duration.milliseconds(600)
    private static let environment = ToolEnvironment(path: "/usr/bin:/bin")

    private final class Counter: Sendable {
        let value = Mutex<Int64>(0)
        func add(_ amount: Int64) { value.withLock { $0 += amount } }
        func hear(_ news: EngineFetch.News) { if case .arrived(let bytes, _) = news { add(bytes) } }
    }

    /// Time that passes only when a test says so, so a busy machine makes no step look silent.
    private final class Hands: Sendable {
        private let time = Mutex(ContinuousClock.now)
        var now: ContinuousClock.Instant { time.withLock { $0 } }
        func advance(_ amount: Duration) { time.withLock { $0 += amount } }
    }

    private static func inFolder(at now: @escaping @Sendable () -> ContinuousClock.Instant = { [hands = Hands()] in hands.now }, _ work: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "network-step-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await NetworkStep.$patience.withValue(NetworkStep.Patience(silence: silence, look: .milliseconds(20), pauses: [.milliseconds(10), .milliseconds(10)], now: now)) { try await work(folder) }
    }

    @Test func aTransferThatWentSilentIsEndedAndTriedAgain() async throws {
        try await Self.inFolder(at: { .now }) { folder in
            let tries = Counter()
            let error = await #expect(throws: Reason.self) {
                try await NetworkStep(writes: [folder]).persist { () async throws(Reason) in
                    tries.add(1)
                    return try await Tool.output("/bin/sh", ["-c", "echo part >> \(folder.path)/file; exec sleep 50"], environment: Self.environment)
                }
            }
            #expect(error?.code == Reason.offline.code && error?.details["error"]?.isEmpty == false)
            #expect(tries.value.withLock { $0 } == 3)
        }
    }

    @Test func aSlowTransferIsLeftAloneAndSaysWhatArrived() async throws {
        let hands = Hands()
        try await Self.inFolder(at: { hands.now }) { folder in
            let counter = Counter(), file = folder.appending(path: "file")
            try Data().write(to: file)
            let arriving = try FileHandle(forWritingTo: file)
            try await EngineFetch.$report.withValue({ counter.hear($0) }) {
                try await NetworkStep(writes: [folder]).persist { () async throws(Reason) in
                    for part in 1...5 {
                        arriving.write(Data("12345".utf8))
                        while counter.value.withLock({ $0 }) < part * 5 { guard (try? await Task.sleep(for: .milliseconds(5))) != nil else { throw .cancelled } }
                        hands.advance(Self.silence * 2 / 3)
                    }
                }
            }
            #expect(counter.value.withLock { $0 } == 25)
            try await EngineFetch.$report.withValue({ counter.hear($0) }) {
                _ = try await NetworkStep(writes: [folder]).run("/bin/sh", ["-c", "printf 12345 >> \(folder.path)/file"], environment: Self.environment)
            }
            #expect(counter.value.withLock { $0 } == 30, "also what came between the last look and the end")
        }
    }

    @Test func whatABrokenTransferLostIsNotCountedAndTheWholeIsReached() async throws {
        try await Self.inFolder { folder in
            let counter = Counter(), tries = Counter(), file = folder.appending(path: "pack")
            try await EngineFetch.$report.withValue({ counter.hear($0) }) {
                try await NetworkStep(writes: [folder], expecting: 100).persist { () async throws(Reason) in
                    tries.add(1)
                    let isFirst = tries.value.withLock { $0 } == 1
                    try? Data(count: isFirst ? 60 : 97).write(to: file)
                    guard isFirst else { return }
                    while counter.value.withLock({ $0 }) < 60 { guard (try? await Task.sleep(for: .milliseconds(5))) != nil else { throw .cancelled } }
                    try? FileManager.default.removeItem(at: file)
                    throw .offline
                }
            }
            #expect(counter.value.withLock { $0 } == 100)
        }
    }

    @Test func whatAStepUnpacksIsNotTakenForItsDownload() async throws {
        try await Self.inFolder { folder in
            let counter = Counter()
            try await EngineFetch.$report.withValue({ counter.hear($0) }) {
                try await NetworkStep(writes: [folder], expecting: 100, unpacks: true).persist { () async throws(Reason) in
                    try? Data(count: 1200).write(to: folder.appending(path: "unpacked"))
                    try? await Task.sleep(for: .milliseconds(100))
                    if counter.value.withLock({ $0 }) != 0 { throw .unexpected }
                }
            }
            #expect(counter.value.withLock { $0 } == 100)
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
