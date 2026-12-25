import Foundation
import PotooBuildHost
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct HostCompilerTests {
    private let old = Compiler(version: "27.2", build: "27B52", metal: "metalfe-32023.922.4")
    private let new = Compiler(version: "27.3", build: "27C47", metal: "metalfe-32023.928.1")

    @Test func aNewerCompilerIsOfferedAndNothingIsBuiltUntilItIsAskedFor() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        fixture.engine.setCompiler(.success(old))
        #expect(await fixture.host.readCompilers())
        let manifest = fixture.manifest(base: try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0"))
        try await fixture.host.receive(fixture.request(manifest), from: "friend")
        await fixture.host.waitUntilIdle()
        guard case .built(let installed) = try #require(fixture.transport.messages(BuildFinished.self).last).result else { Issue.record("not built"); return }
        #expect(installed.compiler == old)
        #expect(try #require(await fixture.host.offers().first).hasNewerCompiler(than: installed) == false)

        fixture.engine.setCompiler(.success(new))
        #expect(await fixture.host.readCompilers())
        #expect(await fixture.host.readCompilers() == false)
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.count == 1)
        let catalog = try await fixture.host.catalog()
        #expect(try #require(catalog.engines.first).hasNewerCompiler(than: installed))
        let next = try #require(catalog.games.first?.next?.first)
        #expect(Set(next.parts.filter(\.isRemade).map(\.chunk.role)).contains(.code))

        try await fixture.host.receive(fixture.request(manifest), from: "friend")
        await fixture.host.waitUntilIdle()
        guard case .built(let updated) = try #require(fixture.transport.messages(BuildFinished.self).last).result else { Issue.record("not built"); return }
        #expect(updated.compiler == new)
        #expect(fixture.engine.builds.map(\.toolchain.compiler) == [old, new])
    }

    @Test func withoutACompilerTheEngineStaysOfferedAndSaysWhatIsMissing() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let missing = Reason.noCompiler.with(["version": "27.2"])
        fixture.engine.setCompiler(.failure(missing))
        await #expect(throws: missing) { try await fixture.host.fetchEngines() }
        #expect(await fixture.host.hostEngines().first?.problem == missing)
        #expect(await fixture.host.offers().map(\.current) == ["abc1234"])
        try await fixture.host.receive(fixture.request(fixture.manifest(base: try await fixture.source("Puzzle Game.nsp", "0100000000010000 base 0"))), from: "friend")
        await fixture.host.waitUntilIdle()
        guard case .failed(_, _, let reason) = try #require(fixture.transport.messages(BuildFinished.self).last).result else { Issue.record("built"); return }
        #expect(reason == missing)

        fixture.engine.setCompiler(.success(old))
        try await fixture.host.fetchEngines()
        #expect(await fixture.host.hostEngines().first?.problem == nil)
        #expect(await fixture.host.hostEngines().first?.compiler == old)
    }

    @Test func onlyWhatTheKeyWasMadeFromIsPartOfIt() throws {
        let components = ["xcode": "Xcode 27.2 Build version 27B52"]
        #expect(try BuildKeys.buildKey(manifest: "sha256:00", toolchain: Toolchain(components, compiler: old, developer: "/a")) == BuildKeys.buildKey(manifest: "sha256:00", toolchain: Toolchain(components)))
    }
}
