import Foundation
import PotooBuildHost
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct NextBuildTests {
    private func parts(_ next: NextBuild?) -> [ChunkRole: Bool]? {
        next.map { Dictionary(uniqueKeysWithValues: $0.parts.map { ($0.chunk.role, $0.isRemade) }) }
    }

    @Test func theCatalogSaysWhatTheNextBuildMakesAgain() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0")
        #expect(try await fixture.host.catalog().games[0].next == nil)

        let mod = try await fixture.codeMod("speed.ips", "a code patch")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, codeMods: [mod], engineCommit: "0ld0001")), from: "friend")
        await fixture.host.waitUntilIdle()

        let small = try #require(try await fixture.host.catalog().games[0].next)
        #expect(small.map(\.platform) == [.iOS] && small.map(\.sources) == [[base]])
        #expect(parts(small.first) == [.code: true, .shaderLibrary: false, .gameData: false])

        fixture.engine.setRemade([.code, .shaderLibrary])
        #expect(parts(try await fixture.host.catalog().games[0].next?.first) == [.code: true, .shaderLibrary: true, .gameData: false])

        fixture.engine.setRemade(nil)
        #expect(try await fixture.host.catalog().games[0].next == nil)

        try await fixture.host.receive(fixture.request(fixture.manifest(base: base)), from: "friend")
        await fixture.host.waitUntilIdle()
        let made = try #require(try await fixture.host.catalog().games[0].next)
        #expect(made.count == 1 && made[0].parts.allSatisfy { !$0.isRemade })
    }

    @Test func aBuildWhoseFolderIsGoneSaysNothingAboutTheNext() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: base, engineCommit: "0ld0001")), from: "friend")
        await fixture.host.waitUntilIdle()
        #expect(try await fixture.host.catalog().games[0].next?.count == 1)
        try FileManager.default.removeItem(at: fixture.root.appending(path: "snapshots"))
        #expect(try await fixture.host.catalog().games[0].next == nil)
    }
}
