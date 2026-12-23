import Foundation
import Testing
@testable import PotooSystem

@Suite struct LiveLogTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("live-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func text(_ name: String, in folder: URL) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    @Test func aLaterLaunchAppendsToTheSameFile() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        LiveLog(folder: folder, subsystem: "test").write(area: "startup", line: "first launch", problem: false)
        LiveLog(folder: folder, subsystem: "test").write(area: "startup", line: "second launch", problem: true)
        let log = try text("potoo.log", in: folder)
        #expect(log.contains("startup first launch\n"))
        #expect(log.contains("startup ! second launch\n"))
        #expect(try names(in: folder) == ["potoo.log"])
    }

    @Test func filesSetAsideInTheSameMomentStayApart() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = LiveLog(folder: folder, subsystem: "test", retention: LogRetention(totalBytes: 400, age: 3600))
        for index in 0..<200 {
            log.write(area: "work", line: "line \(index)", problem: false)
            for name in try names(in: folder) {
                #expect(try text(name, in: folder).split(separator: "\n").count == 1)
            }
        }
    }

    @Test func aFullFileIsSetAsideAndTheOldestGoFirst() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let retention = LogRetention(totalBytes: 2_000, age: 3600)
        let log = LiveLog(folder: folder, subsystem: "test", retention: retention)
        for index in 0..<200 { log.write(area: "work", line: "line \(index)", problem: false) }
        let files = try names(in: folder)
        let sizes = try files.map { try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path)[.size] as? Int ?? 0 }
        #expect(files.contains("potoo.log"))
        #expect(files.count > 1)
        #expect(sizes.reduce(0, +) <= retention.totalBytes)
        #expect(try text("potoo.log", in: folder).contains("line 199\n"))
        let everything = try files.map { try text($0, in: folder) }.joined()
        #expect(!everything.contains("work line 0\n"))
        #expect(everything.contains("work line 199\n"))
    }

    @Test func filesOlderThanTheAgeAreDeletedAtLaunch() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = Date(timeIntervalSinceNow: -8 * 24 * 3600)
        for name in ["potoo.prev.log", "potoo.20260101T000000.000Z.log"] {
            let url = folder.appendingPathComponent(name)
            try Data("old\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
        try Data("recent\n".utf8).write(to: folder.appendingPathComponent("potoo.20261220T000000.000Z.log"))
        LiveLog(folder: folder, subsystem: "test").write(area: "startup", line: "launch", problem: false)
        #expect(try names(in: folder) == ["potoo.20261220T000000.000Z.log", "potoo.log"])
    }

    @Test func aCurrentFileLeftUntouchedPastTheAgeStartsAgain() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("potoo.log")
        try Data("stale\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -8 * 24 * 3600)], ofItemAtPath: url.path)
        LiveLog(folder: folder, subsystem: "test").write(area: "startup", line: "launch", problem: false)
        let log = try text("potoo.log", in: folder)
        #expect(!log.contains("stale"))
        #expect(log.contains("startup launch\n"))
    }
}
