import Foundation
import PotooBuildHost
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PackageFormatTests {
    let lantern = "0400000000010000"

    @Test func aFormatIsReadFromTheFileName() {
        let names = ["a.nsp", "a.NSZ", "a.xci", "a.xcz", "a.b.nup", "a.zip", "nup"]
        #expect(names.map(PackageFormat.init(fileName:)) == [.nsp, .nsp, .xci, .xci, .nup, nil, nil])
    }

    @Test func anEngineIsOnlyAskedAboutFormatsItTakes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "formats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let old = TestEngine("old-engine", packageFormats: PackageFormat.nintendoSwitch), new = TestEngine("new-engine")
        let host = try BuildService(layout: HostLayout(root: root.appending(path: "host")), engines: [old, new].map(HostFixture.setup), transport: RecordingTransport())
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
