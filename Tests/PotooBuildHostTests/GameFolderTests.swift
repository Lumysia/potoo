import Foundation
import PotooBuildHost
import PotooInterface
import PSPBuild
import Synchronization
import Testing
import ZIPFoundation

@Suite(.timeLimit(.minutes(1)))
struct GameFolderTests {
    let puzzle = "0100000000010000"

    @Test func gamesAreFoundWhateverTheFoldersLookLike() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle Game/Puzzle Game [v0].nsp", "\(puzzle) base 0", in: games)
        try fixture.file("updates/2024/patch.NSP", "\(puzzle) update 65536", in: games)
        try fixture.file("extras.nsp", "\(puzzle) dlc 0", in: games)
        try fixture.file("Racer/deep/er/Racer.xci", "0100000000020000 base 0", in: games)
        try fixture.file("Racer/notes.txt", "0100000000030000 base 0", in: games)
        try fixture.file(".hidden/Ghost.nsp", "0100000000040000 base 0", in: games)
        let reports = try await fixture.host.scan([games])
        let catalog = try await fixture.host.catalog()
        #expect(catalog.games.map(\.title.rawValue) == [puzzle, "0100000000020000"])
        #expect(catalog.games[0].versions.map(\.number) == [0, 65536])
        #expect(catalog.games[0].dlc.count == 1)
        #expect(reports == [GameFolderReport(path: GameFolderList.normalized(games.path), files: 4, games: 2)])
        #expect(!fixture.host.layout.sources.contains(catalog.games[0].base))
    }

    @Test func aFileThatCantBeReadHoldsBackNoOther() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        try fixture.file("A broken one.nsp", TestEngine.unreadable, in: games)
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: games)
        try await fixture.host.scan([games])
        #expect(try await fixture.host.catalog().games.map(\.title.rawValue) == [puzzle])
    }

    @Test func gamesTheHostCantBuildYetAreNamedWithTheReason() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let engine = fixture.engine
        let version = [EngineVersion(name: "1.0", commit: "abc1234")]
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle Game [\(puzzle)][v0].nsp", "\(puzzle) base 0 name:en=Puzzle_Game", in: games)
        try fixture.file("updates/Puzzle Game [v65536].nsp", "\(puzzle) update 65536", in: games)

        await fixture.host.use([EngineSetup(builder: engine, versions: version, missing: .consoleKeysNeeded)])
        let early = Mutex<[[GameFolderReport]]>([])
        let locked = try await fixture.host.scan([games]) { found in early.withLock { $0.append(found) } }
        #expect(locked.map(\.problem) == [.consoleKeysNeeded])
        #expect(early.withLock { $0 }.first?.map(\.pending) == [2], "the folder is told of before its files are read")
        var catalog = try await fixture.host.catalog()
        #expect(catalog.games.isEmpty)
        #expect(catalog.waiting == [WaitingGame(name: "Puzzle Game", reason: .consoleKeysNeeded)])

        await fixture.host.use([EngineSetup(builder: engine, versions: version)])
        #expect(try await fixture.host.catalog().waiting == [WaitingGame(name: "Puzzle Game", reason: .gameFileNotRead)])
        #expect(try await fixture.host.scan([games]).map(\.problem) == [nil])
        catalog = try await fixture.host.catalog()
        #expect(catalog.games.map(\.title.rawValue) == [puzzle])
        #expect(catalog.waiting == nil)

        await fixture.host.use([EngineSetup(builder: engine, versions: version, setting: .off)])
        #expect(try await fixture.host.catalog().waiting == [WaitingGame(name: "Puzzle Game", reason: .engineOff.with(["engine": "Test Engine"]))])
    }

    @Test func aZipOfConsoleFilesIsNoGameOfAnEngineThatIsOff() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        func zip(_ name: String, _ paths: [String]) throws {
            let archive = try Archive(url: games.appending(path: name), accessMode: .create), data = Data("x".utf8)
            for path in paths { try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { _, _ in data } }
        }
        try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
        try zip("Keys-1.0.0.zip", ["title.keys", "prod.keys"])
        try zip("Firmware.1.0.0.zip", ["89596b0248cd032837452611110074b1.nca", "6a310975542ccd4e31a869690026095c.cnmt.nca"])
        let psp = PSPBuilder(config: PSPConfig(releases: [:]), root: fixture.root.appending(path: "psp"))
        await fixture.host.use([EngineSetup(builder: psp, versions: [], setting: .off)])
        for _ in 1...2 {
            #expect(try await fixture.host.scan([games]) == [GameFolderReport(path: games.path, files: 0, games: 0, pending: 0, problem: nil)])
            #expect(try await fixture.host.catalog().waiting == nil)
        }
        try zip("Lantern DLC.zip", ["PSP/GAME/ULUS10041/PARAM.SFO"])
        try await fixture.host.scan([games])
        #expect(try await fixture.host.catalog().waiting?.map(\.name) == ["Lantern DLC"])
    }

    @Test func aFileThatCantBeReadIsNamedWithWhatWentWrong() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        try fixture.file("Broken.nsp", TestEngine.unreadable, in: games)
        #expect(try await fixture.host.scan([games]).map(\.problem) == [.damagedFile])
        #expect(try await fixture.host.catalog().waiting == [WaitingGame(name: "Broken", reason: .damagedFile)])
    }

    @Test func aLookThatFindsNothingNewReportsNothingNew() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let engine = fixture.engine
        let version = [EngineVersion(name: "1.0", commit: "abc1234")]
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: games)
        try fixture.file("Broken.nsp", TestEngine.unreadable, in: games)
        await fixture.host.use([EngineSetup(builder: engine, versions: version, missing: .consoleKeysNeeded)])

        func look() async throws -> (reports: [[GameFolderReport]], last: [GameFolderReport]) {
            let told = Mutex<[[GameFolderReport]]>([])
            let last = try await fixture.host.scan([games]) { found in told.withLock { $0.append(found) } }
            return (told.withLock { $0 }, last)
        }
        let locked = try await look()
        #expect(locked.reports.first?.map(\.pending) == [2])
        let again = try await look()
        #expect(again.last == locked.last)
        #expect(again.reports.allSatisfy { $0 == locked.last }, "the host watches the folder its report is in")

        await fixture.host.use([EngineSetup(builder: engine, versions: version)])
        let read = try await look()
        #expect(read.reports.first?.map(\.pending) == [2], "an engine that became ready has files to read")
        #expect(read.last.map(\.games) == [1])
        let once = try await look()
        #expect(once.reports.allSatisfy { $0 == read.last }, "a file that stays unreadable isn't news")
    }

    @Test func aFileIsReadOnceAndAgainWhenItChanges() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: games)
        try await fixture.host.scan([games])
        try await fixture.host.scan([games])
        #expect(fixture.engine.described == ["Puzzle.nsp"])
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0 shown=1.0.1", in: games)
        try await fixture.host.scan([games])
        #expect(fixture.engine.described == ["Puzzle.nsp", "Puzzle.nsp"])
        let catalog = try await fixture.host.catalog()
        #expect(catalog.games.map(\.base) == [Digest.sha256(of: Data("\(puzzle) base 0 shown=1.0.1".utf8))])
    }

    @Test func aFolderThatIsAwayKeepsWhatWasReadAndItsGamesWait() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "drive/games")
        let away = fixture.root.appending(path: "unplugged")
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: games)
        try fixture.file("Racer.nsp", "0100000000020000 base 0", in: games)
        try await fixture.host.scan([games])
        try FileManager.default.moveItem(at: games, to: away)
        let gone = try await fixture.host.scan([games])
        #expect(gone.map(\.files) == [2])
        #expect(try await fixture.host.catalog().games.isEmpty)
        try FileManager.default.moveItem(at: away, to: games)
        try await fixture.host.scan([games])
        #expect(try await fixture.host.catalog().games.count == 2)
        #expect(fixture.engine.described.count == 2)
    }

    @Test func aDeletedFileAndARemovedFolderAreForgotten() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let first = fixture.root.appending(path: "first")
        let second = fixture.root.appending(path: "second")
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: first)
        try fixture.file("Racer.nsp", "0100000000020000 base 0", in: first)
        try fixture.file("Flyer.nsp", "0100000000030000 base 0", in: second)
        try await fixture.host.scan([first, second])
        #expect(try await fixture.host.catalog().games.count == 3)
        try FileManager.default.removeItem(at: first.appending(path: "Racer.nsp"))
        try await fixture.host.scan([first, second])
        #expect(try await fixture.host.catalog().games.map(\.title.rawValue) == [puzzle, "0100000000030000"])
        let reports = try await fixture.host.scan([first])
        #expect(reports.map(\.files) == [1])
        #expect(try await fixture.host.catalog().games.map(\.title.rawValue) == [puzzle])
    }

    @Test func aBuildFreezesTheFolderFileItUses() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: games)
        try await fixture.host.scan([games])
        let base = try #require(try await fixture.host.catalog().games.first?.base)
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 1)
        #expect(fixture.host.layout.sources.contains(base))
        guard case .built = try #require(fixture.transport.messages(BuildFinished.self).first).result else { Issue.record("not built"); return }
    }

    @Test func aFileChangedSinceItWasReadIsNotBuiltFrom() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle.nsp", "\(puzzle) base 0", in: games)
        try await fixture.host.scan([games])
        let base = try #require(try await fixture.host.catalog().games.first?.base)
        try fixture.file("Puzzle.nsp", "\(puzzle) base 7", in: games)
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.isEmpty)
        guard case let .failed(_, _, reason) = try #require(fixture.transport.messages(BuildFinished.self).first).result else { Issue.record("not failed"); return }
        #expect(reason.code == Reason.notFound.code)
    }

    @Test func aFolderOnADriveThatIsntConnectedIsToldFromAMissingOne() throws {
        let volumes = FileManager.default.temporaryDirectory.appending(path: "volumes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: volumes) }
        try FileManager.default.createDirectory(at: volumes.appending(path: "Disk/Games"), withIntermediateDirectories: true)
        #expect(FolderPresence.of(volumes.appending(path: "Disk/Games"), volumes: volumes) == .connected)
        #expect(FolderPresence.of(volumes.appending(path: "Disk/Moved"), volumes: volumes) == .missing)
        #expect(FolderPresence.of(volumes.appending(path: "Other Disk/Games"), volumes: volumes) == .disconnected)
        #expect(FolderPresence.of(volumes.deletingLastPathComponent().appending(path: "nowhere-\(UUID().uuidString)"), volumes: volumes) == .missing)
    }

    @Test func theFolderListHoldsEachFolderOnceAndNoFolderInsideAnother() {
        var folders = GameFolderList.adding("/Volumes/Disk/Games/", to: [])
        folders = GameFolderList.adding("/Volumes/Disk/Games", to: folders)
        folders = GameFolderList.adding("/Volumes/Disk/Games/Puzzle", to: folders)
        folders = GameFolderList.adding("/Volumes/Disk/Games 2", to: folders)
        #expect(folders == ["/Volumes/Disk/Games", "/Volumes/Disk/Games 2"])
        #expect(GameFolderList.adding("/Volumes/Disk", to: folders) == ["/Volumes/Disk"])
        #expect(GameFolderList.removing("/Volumes/Disk/Games 2/", from: folders) == ["/Volumes/Disk/Games"])
    }
}
