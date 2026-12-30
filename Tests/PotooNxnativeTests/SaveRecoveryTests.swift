@testable import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

struct DataFileHash: StandInSaves {
    var cloudVersion: SaveVersion?

    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport { SaveReport(local: nil, cloud: cloudVersion) }
    func hash(of save: URL) throws(Reason) -> String? { ShelfOfSaves.text(in: save) }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SaveRecoveryTests {
    @Test func aCloneWhoseHashNeverCameIsStillACommit() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: DataFileHash())
        let plan = try game.plan("frame unhashed:1:1:cafe kill")
        let session = try await runtime.start(plan)
        var events: [EngineEvent] = []
        for await event in session.events() { events.append(event) }
        #expect(events.commits.map(\.digest) == ["cafe"])
        #expect(events.last?.outcome == .killed)
        let restarted = NxnativeStandIn.runtime(at: game.root, saves: DataFileHash())
        let evidence = try #require(await restarted.unsettledSessions().first)
        #expect(evidence.commits.map(\.digest) == ["cafe"])
        let copy = game.root.appendingPathComponent("copy", isDirectory: true)
        try await restarted.snapshotSave(of: game.build.title, part: .player(.primary), commit: 1, to: copy)
        #expect(ShelfOfSaves.text(in: SaveCopy.save(in: copy)) == "cafe")
    }

    @Test func aCloneWhoseHashNeverCameIsSentAsWell() async throws {
        let game = try NxnativeStandIn(), calls = SentCopies()
        defer { game.remove() }
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: calls)
        let cloud = SaveCloudPlace(folder: game.root.appendingPathComponent("cloud", isDirectory: true), people: [.primary: "ana"], device: nil)
        _ = try await game.play(game.plan("frame unhashed:1:1:cafe kill", saves: SavePlan(starts: [:], cloud: cloud)), on: runtime)
        #expect(calls.texts == ["cafe"])
    }

    @Test func aDamagedCounterStopsTheStart() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let titles = game.root.appendingPathComponent("engine/titles/\(game.build.title.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: titles, withIntermediateDirectories: true)
        try Data("not a number".utf8).write(to: titles.appendingPathComponent("last-commit.json"))
        await #expect(throws: Reason.damagedFile.with(["file": "last-commit"])) { try await game.runtime.start(game.plan("exit:0")) }
    }

    @Test func evidenceStaysUntilTheCounterIsSaved() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let (id, _) = try await game.play("frame save:aa exit:0")
        let counter = game.root.appendingPathComponent("engine/titles/\(game.build.title.rawValue)/last-commit.json", isDirectory: true)
        try FileManager.default.createDirectory(at: counter, withIntermediateDirectories: true)
        await game.runtime.forget(id)
        try FileManager.default.removeItem(at: counter)
        #expect(await game.runtime.unsettledSessions().map(\.session) == [id])
        await game.runtime.forget(id)
        #expect(await game.runtime.unsettledSessions().isEmpty)
        let (_, next) = try await game.play("frame save:bb exit:0")
        #expect(next.commits.map(\.number) == [2])
    }

    @Test func theNewestStartCopyWithTheHashIsFound() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-start-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let save = root.appendingPathComponent("save", isDirectory: true)
        let backups = root.appendingPathComponent("save-backups", isDirectory: true)
        for (name, hash) in [("2026-12-14 01.00.00 start", "aa"), ("2026-12-14 02.00.00 start", "bb"), ("2026-12-14 02.00.00 start 2", "aa"), ("2026-12-14 03.00.00 local", "aa")] {
            let copy = backups.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: copy.appendingPathComponent("save"), withIntermediateDirectories: true)
            try Data("\(hash)\t10\n".utf8).write(to: copy.appendingPathComponent(".hash"))
        }
        #expect(StartCopies.find(beside: save, hash: "aa")?.lastPathComponent == "2026-12-14 02.00.00 start 2")
        #expect(StartCopies.find(beside: save, hash: "cc") == nil)
        let target = root.appendingPathComponent("export", isDirectory: true)
        try SaveCopy.clone(try #require(StartCopies.find(beside: save, hash: "bb")), into: target)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path) == ["save"])
    }
}
