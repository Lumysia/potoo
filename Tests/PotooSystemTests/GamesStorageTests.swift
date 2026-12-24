import Foundation
import PotooInterface
@testable import PotooSystem
import Testing

struct GamesStorageTests {
    private struct Place {
        let base: URL
        var root: URL { base.appendingPathComponent("app", isDirectory: true) }
        var volumes: URL { base.appendingPathComponent("Volumes", isDirectory: true) }
        var drive: URL { volumes.appendingPathComponent("Big Drive", isDirectory: true) }

        init() throws {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("games-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: base.appendingPathComponent("Volumes/Big Drive"), withIntermediateDirectories: true)
        }

        func storage() throws -> LiveStorage {
            try LiveStorage(root: root, volumes: volumes)
        }

        func remove() {
            try? FileManager.default.removeItem(at: base)
        }
    }

    private func fillGames(_ folder: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder.appendingPathComponent("chunks"), withIntermediateDirectories: true)
        try manager.createDirectory(at: folder.appendingPathComponent("builds/b1/sub"), withIntermediateDirectories: true)
        try manager.createDirectory(at: folder.appendingPathComponent("partial/p1"), withIntermediateDirectories: true)
        let chunk = folder.appendingPathComponent("chunks/c1")
        try Data(repeating: 7, count: 1000).write(to: chunk)
        try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: chunk.path)
        try manager.linkItem(at: chunk, to: folder.appendingPathComponent("builds/b1/sub/game.bin"))
        try manager.createSymbolicLink(atPath: folder.appendingPathComponent("builds/b1/Current").path, withDestinationPath: "sub")
        try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent("partial/p1/chunk"))
    }

    private func inode(_ url: URL) throws -> Int {
        try #require((FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)?.intValue)
    }

    @Test func gamesStartInTheDefaultFolderWhichIsMadeOnlyWhenUsed() async throws {
        let place = try Place()
        defer { place.remove() }
        let storage = try place.storage()
        #expect(storage.folder(.installs) == place.root.appendingPathComponent("installs", isDirectory: true))
        #expect(!FileManager.default.fileExists(atPath: storage.folder(.installs).path))
        #expect(FileManager.default.fileExists(atPath: storage.folder(.media).path))
        let location = await LiveGamesStorage(storage: storage).location()
        #expect(location.isDefault)
        #expect(location.volumeName.isEmpty)
        #expect(location.availableBytes != nil)
    }

    @Test func aCopyKeepsHardLinksSymbolicLinksAndReadOnlyFiles() throws {
        let place = try Place()
        defer { place.remove() }
        let source = place.base.appendingPathComponent("source", isDirectory: true)
        try fillGames(source)
        #expect(try FolderCopy.size(of: source) == 1010)
        let copy = place.base.appendingPathComponent("copy", isDirectory: true)
        var reported: [Int64] = []
        try FolderCopy.copy(source, to: copy) { reported.append($0) }
        #expect(reported.last == 1010)
        let chunk = copy.appendingPathComponent("chunks/c1")
        #expect(try inode(chunk) == inode(copy.appendingPathComponent("builds/b1/sub/game.bin")))
        #expect(try inode(chunk) != inode(source.appendingPathComponent("chunks/c1")))
        #expect((try FileManager.default.attributesOfItem(atPath: chunk.path)[.posixPermissions] as? NSNumber)?.intValue == 0o444)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("builds/b1/Current").path) == "sub")
        #expect(try Data(contentsOf: copy.appendingPathComponent("partial/p1/chunk")) == Data(repeating: 1, count: 10))
        #expect(try FolderCopy.size(of: copy) == 1010)
    }

    @Test func movingOnOneDriveRenamesTheFolderAndEveryReaderSeesItAtOnce() async throws {
        let place = try Place()
        defer { place.remove() }
        let storage = try place.storage()
        let old = storage.folder(.installs)
        try fillGames(old)
        let chosen = place.base.appendingPathComponent("Games Here", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let games = LiveGamesStorage(storage: storage)
        let plan = try #require(try await games.plan(to: chosen))
        #expect(!plan.copies)
        #expect(plan.bytes == 1010)
        try await games.move(to: chosen) { _ in }
        let moved = chosen.appendingPathComponent("Potoo Games", isDirectory: true)
        #expect(storage.folder(.installs) == moved)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try inode(moved.appendingPathComponent("chunks/c1")) == inode(moved.appendingPathComponent("builds/b1/sub/game.bin")))
        #expect(try place.storage().folder(.installs) == moved)
        #expect(try await games.plan(to: chosen) == nil)

        try await games.move(to: nil) { _ in }
        #expect(storage.folder(.installs) == old)
        #expect(FileManager.default.fileExists(atPath: old.appendingPathComponent("chunks/c1").path))
        #expect(!FileManager.default.fileExists(atPath: place.root.appendingPathComponent(GamesFolderRecord.fileName).path))
        #expect(await games.location().isDefault)
    }

    @Test func aMoveIsRefusedBeforeAnythingChanges() async throws {
        let place = try Place()
        defer { place.remove() }
        let storage = try place.storage()
        try fillGames(storage.folder(.installs))
        let games = LiveGamesStorage(storage: storage)
        await #expect(throws: Reason.gamesLocationInside) { try await games.plan(to: storage.folder(.installs)) }
        let taken = place.base.appendingPathComponent("taken", isDirectory: true)
        try FileManager.default.createDirectory(at: taken.appendingPathComponent("Potoo Games"), withIntermediateDirectories: true)
        try Data().write(to: taken.appendingPathComponent("Potoo Games/note"))
        await #expect(throws: Reason.gamesFolderTaken.with(["folder": taken.appendingPathComponent("Potoo Games", isDirectory: true).path])) { try await games.plan(to: taken) }
        await #expect(throws: Reason.gamesLocationDisconnected.with(["volume": "Gone"])) {
            try await games.plan(to: place.volumes.appendingPathComponent("Gone/Games"))
        }
        await #expect(throws: Reason.notFound.with(["folder": place.base.appendingPathComponent("nowhere").path])) {
            try await games.plan(to: place.base.appendingPathComponent("nowhere"))
        }
        await #expect(throws: Reason.gamesLocationInside) { try await games.move(to: storage.folder(.installs)) { _ in } }
        #expect(storage.folder(.installs) == place.root.appendingPathComponent("installs", isDirectory: true))
        #expect(FileManager.default.fileExists(atPath: storage.folder(.installs).appendingPathComponent("chunks/c1").path))
    }

    @Test(.enabled(if: getuid() != 0, "root writes into any folder")) func aFolderThatCantBeWrittenIsRefusedAndTheGamesStay() async throws {
        let place = try Place()
        let closed = place.base.appendingPathComponent("closed", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
            place.remove()
        }
        let storage = try place.storage()
        let old = storage.folder(.installs)
        try fillGames(old)
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        await #expect(throws: Reason.self) { try await LiveGamesStorage(storage: storage).move(to: closed) { _ in } }
        #expect(storage.folder(.installs) == old)
        #expect(FileManager.default.fileExists(atPath: old.appendingPathComponent("chunks/c1").path))
    }

    @Test(.enabled(if: getuid() != 0, "root writes into any folder")) func aRenameThatFailsLeavesTheGamesFolderWhereItWas() async throws {
        let place = try Place()
        let source = place.base.appendingPathComponent("source", isDirectory: true), games = source.appendingPathComponent("Potoo Games", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
            place.remove()
        }
        try fillGames(games)
        let stored = GamesFolderRecord.Stored(folder: games.path)
        try stored.write(to: place.root)
        let storage = try place.storage()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: source.path)
        let chosen = place.base.appendingPathComponent("open", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        await #expect(throws: Reason.self) { try await LiveGamesStorage(storage: storage).move(to: chosen) { _ in } }
        #expect(storage.folder(.installs) == games)
        #expect(try GamesFolderRecord.Stored.read(from: place.root) == stored)
    }

    @Test func theFolderLeftBehindIsNeverDeletedWhileTheNewOneIsMissing() throws {
        let place = try Place()
        defer { place.remove() }
        let old = place.root.appendingPathComponent("installs", isDirectory: true)
        try fillGames(old)
        try GamesFolderRecord.Stored(folder: place.base.appendingPathComponent("removed/since/Potoo Games").path, leaving: old.path).write(to: place.root)
        let folder = try place.storage().folder(.installs)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("chunks/c1").path))
    }

    @Test func gamesOnADriveThatIsAwayCantMoveAndNothingIsMadeThere() async throws {
        let place = try Place()
        defer { place.remove() }
        let away = place.volumes.appendingPathComponent("Away/Potoo Games", isDirectory: true)
        try GamesFolderRecord.Stored(folder: away.path).write(to: place.root)
        let storage = try place.storage()
        let games = LiveGamesStorage(storage: storage)
        let location = await games.location()
        #expect(location.presence == .disconnected)
        #expect(location.volumeName == "Away")
        #expect(location.availableBytes == nil)
        await #expect(throws: Reason.gamesLocationDisconnected.with(["volume": "Away"])) { try await games.plan(to: nil) }
        await #expect(throws: Reason.gamesLocationDisconnected.with(["volume": "Away"])) { try await storage.availableBytes(in: .installs) }
        #expect(!FileManager.default.fileExists(atPath: place.volumes.appendingPathComponent("Away").path))
    }

    @Test func aMoveCutShortIsFinishedWhenTheDeviceOpensAgain() throws {
        let place = try Place()
        defer { place.remove() }
        let old = place.root.appendingPathComponent("installs", isDirectory: true)
        let copied = place.drive.appendingPathComponent("Potoo Games", isDirectory: true)
        let mark = MoveMark()
        try fillGames(old)
        try mark.put(in: old)
        try FolderCopy.copy(old, to: copied) { _ in }
        try GamesFolderRecord.Stored(folder: copied.path, leaving: old.path, mark: mark).write(to: place.root)
        #expect(try place.storage().folder(.installs) == copied)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try GamesFolderRecord.Stored.read(from: place.root) == GamesFolderRecord.Stored(folder: copied.path))
        #expect(try names(in: copied) == ["builds", "chunks", "partial"])

        let renamed = place.root.appendingPathComponent("Renamed", isDirectory: true)
        try FileManager.default.createDirectory(at: renamed, withIntermediateDirectories: true)
        let target = renamed.appendingPathComponent("Potoo Games", isDirectory: true)
        try FileManager.default.moveItem(at: copied, to: old)
        try GamesFolderRecord.Stored(folder: target.path, leaving: old.path).write(to: place.root)
        #expect(try place.storage().folder(.installs) == target)
        #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent("chunks/c1").path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test(arguments: [nil, "Someone's Note"]) func gamesThatNeverLeftStayWhenSomethingElseTookTheirNewPlace(_ found: String?) throws {
        let place = try Place()
        defer { place.remove() }
        let old = place.root.appendingPathComponent("installs", isDirectory: true)
        let taken = place.drive.appendingPathComponent("Potoo Games", isDirectory: true)
        try fillGames(old)
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        if let found { try Data(found.utf8).write(to: taken.appendingPathComponent(found)) }
        let mark = UUID().uuidString
        try Data().write(to: old.appendingPathComponent(".potoo-move-\(mark)"))
        try write(["folder": taken.path, "leaving": old.path, "mark": mark], to: place.root)
        #expect(try place.storage().folder(.installs) == old)
        #expect(try names(in: old) == ["builds", "chunks", "partial"])
        #expect(try names(in: taken) == [found].compactMap(\.self))
        #expect(!FileManager.default.fileExists(atPath: place.root.appendingPathComponent(GamesFolderRecord.fileName).path))
    }

    @Test func aFolderThatIsntTheMovedOriginalIsNeverDeleted() throws {
        let place = try Place()
        defer { place.remove() }
        let left = place.drive.appendingPathComponent("Potoo Games", isDirectory: true)
        let moved = place.base.appendingPathComponent("moved/Potoo Games", isDirectory: true)
        try fillGames(left)
        try fillGames(moved)
        let mark = UUID().uuidString
        try Data().write(to: moved.appendingPathComponent(".potoo-move-\(mark)"))
        try write(["folder": moved.path, "leaving": left.path, "mark": mark], to: place.root)
        #expect(try place.storage().folder(.installs) == moved)
        #expect(try names(in: left) == ["builds", "chunks", "partial"])
        #expect(try names(in: moved) == ["builds", "chunks", "partial"])
    }

    @Test func aCopyCutShortIsClearedAndTheGamesStay() throws {
        let place = try Place()
        defer { place.remove() }
        let old = place.root.appendingPathComponent("installs", isDirectory: true)
        try fillGames(old)
        let mark = MoveMark()
        try mark.put(in: old)
        let staging = mark.staging(for: place.drive.appendingPathComponent("Potoo Games", isDirectory: true))
        try fillGames(staging)
        try GamesFolderRecord.Stored(staging: staging.path, mark: mark).write(to: place.root)
        #expect(try place.storage().folder(.installs) == old)
        #expect(try names(in: old) == ["builds", "chunks", "partial"])
        #expect(try names(in: place.drive) == [])
    }

    @Test func whatAlreadyHasTheFoldersNameIsNeverReplaced() async throws {
        let place = try Place()
        defer { place.remove() }
        let storage = try place.storage()
        try fillGames(storage.folder(.installs))
        let games = LiveGamesStorage(storage: storage)
        let theirs = place.drive.appendingPathComponent("Potoo Games")
        let refusal = Reason.gamesFolderTaken.with(["folder": theirs.path])
        try Data("theirs".utf8).write(to: theirs)
        await #expect(throws: refusal) { try await games.move(to: place.drive) { _ in } }
        #expect(try Data(contentsOf: theirs) == Data("theirs".utf8))
        try FileManager.default.removeItem(at: theirs)
        try FileManager.default.createSymbolicLink(at: theirs, withDestinationURL: place.volumes)
        await #expect(throws: refusal) { try await games.move(to: place.drive) { _ in } }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: theirs.path) == place.volumes.path)
        #expect(try names(in: storage.folder(.installs)) == ["builds", "chunks", "partial"])
    }

    @Test(.enabled(if: Self.hasSecondVolume, "needs a second volume")) func movingToAnotherDriveTouchesNothingElseThere() async throws {
        let place = try Place()
        let root = Self.secondVolume.appendingPathComponent("games-\(UUID().uuidString)", isDirectory: true)
        defer {
            place.remove()
            try? FileManager.default.removeItem(at: root)
        }
        let storage = try LiveStorage(root: root, volumes: place.volumes)
        let old = storage.folder(.installs)
        try fillGames(old)
        let theirs = place.drive.appendingPathComponent(".Potoo Games.moving", isDirectory: true)
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        try Data("theirs".utf8).write(to: theirs.appendingPathComponent("note"))
        let games = LiveGamesStorage(storage: storage)
        #expect(try await games.plan(to: place.drive)?.copies == true)
        try await games.move(to: place.drive) { _ in }
        let moved = place.drive.appendingPathComponent("Potoo Games", isDirectory: true)
        #expect(storage.folder(.installs) == moved)
        #expect(try names(in: moved) == ["builds", "chunks", "partial"])
        #expect(try Data(contentsOf: theirs.appendingPathComponent("note")) == Data("theirs".utf8))
        #expect(try names(in: place.drive) == [".Potoo Games.moving", "Potoo Games"])
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    private static let secondVolume = URL(fileURLWithPath: "/dev/shm", isDirectory: true)

    private static var hasSecondVolume: Bool {
        FileManager.default.isWritableFile(atPath: secondVolume.path) && !Volume.same(secondVolume, FileManager.default.temporaryDirectory)
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func write(_ record: [String: String], to root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: root.appendingPathComponent(GamesFolderRecord.fileName))
    }
}

private extension GamesFolderRecord.Stored {
    func write(to root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: root.appendingPathComponent(GamesFolderRecord.fileName))
    }

    static func read(from root: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: root.appendingPathComponent(GamesFolderRecord.fileName)))
    }
}
