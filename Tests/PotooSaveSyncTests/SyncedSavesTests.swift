import Foundation
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooSaveSync

private struct SharedFolderChannel: SaveChannel {
    let shared = TemporaryFolder("channel")
    let hub = EventHub<[URL]>()
    var root: URL { shared.url }
    var files: any ChannelFiles { PlainFiles() }

    func status() async -> SaveCloudStatus { .available }
    func folder() async throws(Reason) -> URL { root }
    func changes() -> AsyncStream<[URL]> { hub.subscribe() }

    func tree() throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted() }
}

private actor MovingChannel: SaveChannel {
    let shared = TemporaryFolder("moving")
    nonisolated let files: any ChannelFiles = PlainFiles()
    private var asked = 0

    func status() async -> SaveCloudStatus { .available }
    nonisolated func changes() -> AsyncStream<[URL]> { AsyncStream { $0.finish() } }

    func folder() async throws(Reason) -> URL {
        asked += 1
        return shared.url.appendingPathComponent("root-\(asked)", isDirectory: true)
    }
}

@Suite struct SyncedSavesTests {
    private let title: TitleID = "0100F00D00010000", ana: PersonRef = "person-1", noor: PersonRef = "person-2"

    private func entry(_ id: String, by device: DeviceRef) -> SaveLineageEntry {
        SaveLineageEntry(id: id, title: title, part: .player(.primary), digest: Digest("d-\(id)"), parents: [], device: device, gameBuild: "build", at: Date(timeIntervalSince1970: 1_800_000_000), origin: .played)
    }

    @Test func everySaveIsWhereItAlwaysWas() async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        let place = try await saves.place(of: title, people: [.primary: ana], device: ana)
        try await saves.append(entry("a", by: "phone"), owner: .person(ana), by: "phone")
        #expect(try channel.tree() == [
            "Saves",
            "Saves/0100F00D00010000",
            "Saves/0100F00D00010000/lineage",
            "Saves/0100F00D00010000/lineage/phone.lineage",
            "Saves/0100F00D00010000/p_a5473cbf0c8ee48b",
            "Saves/0100F00D00010000/p_a5473cbf0c8ee48b/0100F00D00010000",
        ])
        #expect(place.folder(of: .player(.primary)) == channel.root.appendingPathComponent("Saves/0100F00D00010000", isDirectory: true))
        #expect(place.folder(of: .device) == channel.root.appendingPathComponent("Saves/0100F00D00010000/p_a5473cbf0c8ee48b/0100F00D00010000", isDirectory: true))
    }

    @Test func aGameOfAnotherPlatformHasItsSavesTheSameWay() async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana), kite: TitleID = "KITE-LANTERN01"
        let place = try await saves.place(of: kite, people: [.primary: ana], device: ana)
        #expect(place.folder(of: .player(.primary)) == channel.root.appendingPathComponent("Saves/KITE-LANTERN01", isDirectory: true))
        #expect(place.folder(of: .device) == channel.root.appendingPathComponent("Saves/KITE-LANTERN01/p_a5473cbf0c8ee48b/KITE-LANTERN01", isDirectory: true))
    }

    @Test func onlyFoldersNamedLikeAGameAreGames() {
        let folders = SaveFolders(shared: URL(filePath: "/shared", directoryHint: .isDirectory))
        let names = ["0100F00D00010000", "PSP-ULUS10041", "trial-\(UUID().uuidString)", ".DS_Store", "0100F00D00010000 2"]
        let files = names.map { folders.saves.appendingPathComponent($0).appendingPathComponent("save.dmsync") }
        #expect(folders.titles(of: files + [folders.saves.appendingPathComponent("trial-\(UUID().uuidString)")]) == ["0100F00D00010000", "PSP-ULUS10041"])
    }

    @Test func everySaveOfAPlaceIsInOneFolderThoughTheChannelMoves() async throws {
        let place = try await SyncedSaves(over: MovingChannel(), of: ana).place(of: title, people: [.primary: ana], device: ana)
        let players = try #require(place.saves[.player(.primary)]), device = try #require(place.saves[.device])
        #expect(device.game == players.game)
        #expect(device.folder.path.hasPrefix(players.folder.path))
    }

    @Test func aHistoryIsWhatEveryDeviceWroteOfOnePerson() async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        try await saves.append(entry("a", by: "phone"), owner: .person(ana), by: "phone")
        try await saves.append(entry("b", by: "mac"), owner: .person(ana), by: "mac")
        try await saves.append(entry("c", by: "mac"), owner: .person(noor), by: "mac")
        let history = try await saves.lineage(of: title, owner: .person(ana), as: .player(.primary))
        #expect(Set(history.entries.map(\.id)) == ["a", "b"])
    }

    @Test func aFileThatIsDamagedOrCannotBeReadIsNotPassedOver() async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        func history() async throws -> SaveLineage { try await saves.lineage(of: title, owner: .person(ana), as: .player(.primary)) }
        #expect(try await history().isWhole)
        try await saves.append(entry("a", by: "phone"), owner: .person(ana), by: "phone")
        try await saves.append(entry("b", by: "mac"), owner: .person(noor), by: "mac")
        #expect(try await history().isWhole)
        let folder = channel.root.appendingPathComponent("Saves/0100F00D00010000/lineage", isDirectory: true)
        let mac = folder.appendingPathComponent("mac.lineage")
        try (Data(contentsOf: mac) + Data("half a li".utf8)).write(to: mac)
        let damaged = try await history()
        #expect(damaged.entries.map(\.id) == ["a"])
        #expect(damaged.damaged == ["mac"])
        try await saves.mend(title, by: "mac")
        #expect(try await history().isWhole)
        #expect(try await saves.lineage(of: title, owner: .person(noor), as: .player(.primary)).entries.map(\.id) == ["b"])

        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        await #expect(throws: Reason.self) { try await history() }
    }

    @Test(arguments: ["mac (conflicted copy 2026-12-29)", "mac.sync-conflict-20261229-101500-ABCDEFG", "mac 2", "mac (1)", "mac_conflict-20261229-101500", "mac.Conflict"])
    func aSyncToolsCopyOfAHistoryIsReadButNeverCalledDamaged(name: String) async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        func history() async throws -> SaveLineage { try await saves.lineage(of: title, owner: .person(ana), as: .player(.primary)) }
        try await saves.append(entry("a", by: "mac"), owner: .person(ana), by: "mac")
        let folder = channel.root.appendingPathComponent("Saves/0100F00D00010000/lineage", isDirectory: true)
        let mac = folder.appendingPathComponent("mac.lineage"), copy = folder.appendingPathComponent("\(name).lineage")
        try (Data(contentsOf: mac) + LineageFile.line(entry("b", by: "mac"), owner: .person(ana)) + Data("half a li".utf8)).write(to: copy)
        let found = try await history()
        #expect(found.isWhole)
        #expect(Set(found.entries.map(\.id)) == ["a", "b"])
        try FileManager.default.removeItem(at: mac)
        #expect(try await !history().isWhole)
    }

    @Test(arguments: ["macbook", "mac-2", "mac_studio", "mac.old"]) func aDeviceNamedLikeAnotherIsNoCopyOfIt(name: String) async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        try await saves.append(entry("a", by: "mac"), owner: .person(ana), by: "mac")
        let folder = channel.root.appendingPathComponent("Saves/0100F00D00010000/lineage", isDirectory: true)
        try (LineageFile.header() + Data("half a li".utf8)).write(to: folder.appendingPathComponent("\(name).lineage"))
        #expect(try await saves.lineage(of: title, owner: .person(ana), as: .player(.primary)).damaged == [DeviceRef(name)])
    }

    @Test func savesFromBeforeTheyWereSeparateAreFoundWhereTheyWere() async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        #expect(try await saves.jointSaves(of: title) == nil)
        let folder = channel.root.appendingPathComponent("p_a5473cbf0c8ee48b/0100F00D00010000", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: folder.appendingPathComponent("save.dmsync"))
        #expect(try await saves.jointSaves(of: title) == JointCloudSaves(folder: folder, history: []))
    }

    @Test func aChangedFileNamesItsGame() async throws {
        let channel = SharedFolderChannel(), saves = SyncedSaves(over: channel, of: ana)
        var changes = saves.changes().makeAsyncIterator()
        channel.hub.send(["Console/amiibo.bin", "Saves/.DS_Store", "Saves/0100F00D00010000/lineage/mac.lineage"].map { channel.root.appendingPathComponent($0) })
        #expect(await changes.next() == title)
    }
}
