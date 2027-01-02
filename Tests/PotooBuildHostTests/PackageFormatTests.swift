import Foundation
import PotooBuildHost
import PotooConsole
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PackageFormatTests {
    let lantern = "0400000000010000"

    @Test func aFormatIsReadFromTheFileName() {
        let names = ["a.nsp", "a.NSZ", "a.xci", "a.xcz", "a.b.nup", "a.zip", "nup"]
        let formats: [PackageFormat] = [.nsp, .xci, .nup]
        #expect(names.map { formats.format(of: $0) } == [.nsp, .nsp, .xci, .xci, .nup, nil, nil])
    }

    @Test func anEngineIsOnlyAskedAboutFormatsItTakes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "formats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let old = TestEngine("old-engine", packageFormats: [.nsp, .xci]), new = TestEngine("new-engine")
        let host = try BuildService(layout: HostLayout(root: root.appending(path: "host"), home: root.appending(path: "host")), engines: [old, new].map(HostFixture.setup), transport: RecordingTransport())
        let games = root.appending(path: "games")
        try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
        try Data("0100000000010000 base 0".utf8).write(to: games.appending(path: "Puzzle.nsp"))
        try Data("\(lantern) base 65536".utf8).write(to: games.appending(path: "Lantern.nup"))
        try await host.scan([games])
        try await host.describeControl()
        #expect(old.described == ["Puzzle.nsp"])
        #expect(new.described == ["Lantern.nup", "Puzzle.nsp"])
        let found = try await host.catalog().games
        #expect(found.map(\.title.rawValue) == ["0100000000010000", lantern])
        #expect(found[1].versions.map { $0.engines.keys.map(\.rawValue) } == [["new-engine"]])
    }

    @Test func twoPlatformsMayShareAnEnding() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "formats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let kite = TestEngine("kite-engine", packageFormats: [PackageFormat("kite-disc", endings: ["disc", "box"])]), gull = TestEngine("gull-engine", packageFormats: [PackageFormat("gull-disc", endings: ["disc"])])
        let host = try BuildService(layout: HostLayout(root: root.appending(path: "host"), home: root.appending(path: "host")), engines: [kite, gull].map(HostFixture.setup), transport: RecordingTransport())
        let games = root.appending(path: "games")
        try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
        try Data("KITE-LANTERN01 base 0".utf8).write(to: games.appending(path: "Lantern.disc"))
        try Data("KITE-PUZZLE01 base 0".utf8).write(to: games.appending(path: "Puzzle.box"))
        try Data("0100000000010000 base 0".utf8).write(to: games.appending(path: "Other.nsp"))
        try await host.scan([games])
        #expect(kite.described == ["Lantern.disc", "Puzzle.box"])
        #expect(gull.described == ["Lantern.disc"])
        #expect(try await host.catalog().games.map(\.title) == ["KITE-LANTERN01", "KITE-PUZZLE01"])
    }

    @Test func aFileOneEngineDoesNotKnowIsOnlyNoGameOnceEveryEngineHasReadIt() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let first = TestEngine("first-engine"), second = TestEngine("second-engine")
        second.setReady([])
        await fixture.host.use([first, second].map(HostFixture.setup))
        await #expect(throws: Reason.engineNotSetUp) { _ = try await fixture.source("Lantern.nsp", "sealed") }
        second.setReady(["abc1234"])
        second.read("sealed", as: TestEngine.unreadable)
        await fixture.host.use([first, second].map(HostFixture.setup))
        await #expect(throws: Reason.damagedFile) { _ = try await fixture.source("Lantern.nsp", "sealed") }
        second.read("sealed", as: "\(lantern) base 0")
        let digest = try await fixture.source("Lantern.nsp", "sealed")
        #expect(try await fixture.host.catalog().games.map(\.base) == [digest])
    }

    @Test(arguments: [("KITE-PUZZLE01 base 0", ["first-engine", "agreeing-engine"]), ("KITE-LANTERN01 update 5", ["first-engine", "second-engine", "late-engine", "agreeing-engine"]), ("KITE-LANTERN01 base 5", ["first-engine", "second-engine", "late-engine", "agreeing-engine"])] as [(String, Set<EngineID>)])
    func onlyAnEngineThatFindsAnotherGameInAFileIsNotOfferedForIt(other: String, offered: Set<EngineID>) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "formats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = TestEngine("first-engine"), second = TestEngine("second-engine"), late = TestEngine("late-engine"), agreeing = TestEngine("agreeing-engine")
        for engine in [second, late] { engine.read("KITE-LANTERN01 base 0", as: other) }
        let host = try BuildService(layout: HostLayout(root: root.appending(path: "host"), home: root.appending(path: "host")), engines: [first, second].map(HostFixture.setup), transport: RecordingTransport())
        let games = root.appending(path: "games")
        try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
        try Data("KITE-LANTERN01 base 0".utf8).write(to: games.appending(path: "Lantern.nsp"))
        try await host.scan([games])
        await host.use([first, second, late, agreeing].map(HostFixture.setup))
        try await host.describeControl()
        #expect(late.described == ["Lantern.nsp"])
        let found = try await host.catalog().games
        #expect(found.map(\.title) == ["KITE-LANTERN01"])
        #expect(found.first.map { Set($0.versions.flatMap(\.engines.keys)) } == offered)
    }

    @Test func anUpdateWaitsForAnEngineThatPutsItOverItsBase() async throws {
        let fixture = try HostFixture(pipelineArchives: false)
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Lantern.nup", "\(lantern) base 65536")
        let copies = [try await fixture.source("Lantern 1.1.nup", "\(lantern) update 131072 layered"), try await fixture.source("Lantern 1.1 again.nup", "\(lantern) update 131072 layered shown=1.1")]
        let middle = try #require(copies.min())
        let top = try await fixture.source("Lantern 1.2.nup", "\(lantern) update 196608 layered")
        let addOn = try await fixture.source("Lantern Extras.nup", "\(lantern) dlc 0")
        let alone = try #require(try await fixture.host.catalog().games.first)
        #expect(alone.base == base && alone.versions.map(\.number) == [65536] && alone.dlc.isEmpty)

        var manifest = fixture.manifest(base: base, update: top)
        manifest.title = TitleID(lantern)
        try await fixture.host.receive(fixture.request(manifest), from: "mika")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.isEmpty)

        fixture.engine.combineNups(at: ["abc1234"])
        let whole = try #require(try await fixture.host.catalog().games.first)
        #expect(whole.versions.map(\.number) == [65536, 131072, 131072, 196608])
        #expect(whole.dlc.map(\.digest) == [addOn])
        try await fixture.host.receive(fixture.request(manifest), from: "mika")
        await fixture.host.waitUntilIdle()
        let job = try #require(fixture.engine.builds.first)
        let staged = try FileManager.default.contentsOfDirectory(atPath: job.packageFolder.path)
        #expect(Set(staged) == Set([base, middle, top].map { $0.rawValue.dropFirst("sha256:".count) + ".nup" }))
        #expect(try job.buildKey != BuildKeys.buildKey(manifest: BuildKeys.manifestDigest(manifest), toolchain: job.toolchain))
        #expect(try job.buildKey == BuildKeys.buildKey(manifest: BuildKeys.manifestDigest(manifest), toolchain: job.toolchain, layers: [middle]))
    }
}
