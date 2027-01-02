import Foundation
import GRDB
@testable import PotooBuildHost
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct HostLibraryTests {
    private let puzzle: TitleID = "0100000000010000"

    private func gamesFolder(of fixture: HostFixture) throws -> URL {
        fixture.engine.setShopArt(.banner, Data("wide".utf8), for: puzzle)
        let games = fixture.root.appending(path: "games")
        try fixture.file("Puzzle.nsp", "\(puzzle.rawValue) base 0 en-US=art name:en-US=Puzzle", in: games)
        return games
    }

    @Test func anotherBuildsFolderKeepsTheListOfGamesAndReadsNothingAgain() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = try gamesFolder(of: fixture)
        try await fixture.host.scan([games])
        #expect(try await fixture.host.findShopArt())
        let before = try await fixture.host.catalog().games
        #expect(before.map(\.title) == [puzzle] && before[0].covers.count == 1 && before[0].banner != nil)
        let described = fixture.engine.described

        let moved = try BuildService(layout: HostLayout(root: fixture.root.appending(path: "Drive/Mine"), home: fixture.root), engines: [fixture.setup], transport: fixture.transport)
        #expect(try await moved.catalog().games == before, "listed before anything is looked at")
        let reports = try await moved.scan([games])
        try await moved.describeControl()
        #expect(try await moved.findShopArt())
        #expect(reports.map(\.games) == [1] && fixture.engine.described == described)
        #expect(fixture.engine.shopAsks(.banner) == [puzzle])
        let cover = try #require(before[0].covers.values.first)
        #expect(try await moved.storedFile(of: cover.digest).map { try Data(contentsOf: $0) } == Data("art".utf8))

        try await moved.receive(fixture.request(fixture.manifest(base: before[0].base)), from: "alice")
        await moved.waitUntilIdle()
        #expect(fixture.engine.builds.count == 1)
    }

    @Test func whatAnEarlierHostKnewIsTakenOverFromItsBuildsFolder() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let games = try gamesFolder(of: fixture), file = games.appending(path: "Puzzle.nsp")
        try await fixture.host.scan([games])
        let layout = HostLayout(root: fixture.root.appending(path: "old/Builds"), home: fixture.root.appending(path: "old"))
        let queue = try open(layout)
        let cover = try layout.chunks.add(try fixture.original("cover", "art")), banner = try layout.chunks.add(try fixture.original("banner", "wide")), built = try layout.chunks.add(try fixture.original("built", "built"))
        let (sources, files, engines) = try await fixture.host.library.read { db in (try SourceRow.fetchAll(db), try SourceFileRow.fetchAll(db), try SourceEngineRow.fetchAll(db)) }
        try await queue.write { db in
            for row in sources { try row.insert(db) }
            for row in files { try row.insert(db) }
            for row in engines { try row.insert(db) }
            try ControlRow(source: sources[0].digest, covers: try Wire.encode(["en-US": CoverImage(digest: cover, size: 3)]), displayVersion: nil, names: try Wire.encode(["en-US": "Puzzle"])).insert(db)
            try ShopArtRow(title: puzzle.rawValue, kind: .banner, stored: banner.rawValue).insert(db)
            try ShopArtRow(title: puzzle.rawValue, kind: .cover, stored: "sha256:" + String(repeating: "0", count: 64)).insert(db)
            for stored in [cover, banner, built] { try ChunkRow(fileID: "file:" + stored.rawValue, stored: stored.rawValue).insert(db) }
        }
        try queue.close()
        let described = fixture.engine.described

        for _ in 1...2 {
            let host = try BuildService(layout: layout, engines: [fixture.setup], transport: fixture.transport)
            #expect(try await host.catalog().games.map(\.title) == [puzzle])
            try await host.scan([games])
            try await host.describeControl()
            let game = try #require(try await host.catalog().games.first)
            #expect(game.covers.values.map(\.digest) == [Digest("file:" + cover.rawValue)] && game.banner?.digest == Digest("file:" + banner.rawValue))
            #expect(fixture.engine.described == described)
            #expect(!layout.chunks.contains(cover) && !layout.chunks.contains(banner) && layout.chunks.contains(built))
        }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    private func open(_ layout: HostLayout) throws -> DatabaseQueue {
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
        let queue = try DatabaseQueue(path: layout.database.path)
        try HostDatabase.migrator.migrate(queue, upTo: "buildhost.shop-art")
        return queue
    }
}
