import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

struct DataFileHash: SaveCalls {
    func report(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> SaveReport { SaveReport(local: nil, cloud: nil) }
    func exportCloud(of title: TitleID, slot: UserSlot, cloudFolder: URL, to target: URL) throws(Reason) {}
    func send(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> Bool { true }
    func restore(of title: TitleID, slot: UserSlot, from source: URL) throws(Reason) -> SaveVersion { throw Reason.unsupported }
    func exportLocal(of title: TitleID, slot: UserSlot, to target: URL) throws(Reason) {}
    func hash(of save: URL) throws(Reason) -> String? {
        (try? String(contentsOf: save.appendingPathComponent("data.bin"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SaveRecoveryTests {
    @Test func aCloneWhoseHashNeverCameIsStillACommit() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let runtime = FakeGame.runtime(at: game.root, saves: DataFileHash())
        let plan = game.plan("start frame unhashed:1:1:cafe kill")
        let session = try await runtime.start(plan)
        var events: [EngineEvent] = []
        for await event in session.events() { events.append(event) }
        #expect(events.contains(where: { if case .saveCommitted(let commit) = $0 { commit.number == 1 && commit.digest == "cafe" } else { false } }))
        #expect(events.last?.outcome == .killed)
        let restarted = FakeGame.runtime(at: game.root, saves: DataFileHash())
        let evidence = try #require(await restarted.unsettledSessions().first)
        #expect(evidence.commits.map(\.digest) == ["cafe"])
        let copy = game.root.appendingPathComponent("copy", isDirectory: true)
        try await restarted.snapshotSave(of: game.build.title, slot: .primary, commit: 1, to: copy)
        #expect(try String(contentsOf: copy.appendingPathComponent("save/data.bin"), encoding: .utf8) == "cafe\n")
    }

    @Test func aDamagedCounterStopsTheStart() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let titles = game.root.appendingPathComponent("engine/titles/\(game.build.title.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: titles, withIntermediateDirectories: true)
        try Data("not a number".utf8).write(to: titles.appendingPathComponent("last-commit.json"))
        await #expect(throws: Reason.damagedFile.with(["file": "last-commit"])) { try await game.runtime.start(game.plan("start exit:0")) }
    }

    @Test func evidenceStaysUntilTheCounterIsSaved() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let (id, _) = try await game.play("start frame go commit:1:1:aa end:quit exit:0")
        let counter = game.root.appendingPathComponent("engine/titles/\(game.build.title.rawValue)/last-commit.json", isDirectory: true)
        try FileManager.default.createDirectory(at: counter, withIntermediateDirectories: true)
        await game.runtime.forget(id)
        try FileManager.default.removeItem(at: counter)
        #expect(await game.runtime.unsettledSessions().map(\.session) == [id])
        await game.runtime.forget(id)
        #expect(await game.runtime.unsettledSessions().isEmpty)
        let (_, next) = try await game.play("start frame go commit:1:1:bb end:quit exit:0")
        #expect(next.compactMap { if case .saveCommitted(let commit) = $0 { commit.number } else { nil } } == [2])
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
