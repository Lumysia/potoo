#if os(macOS)
import BurrowFake
import Foundation
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PotooTestSupport
import Testing
@testable import NX2PotooCommands

@MainActor
@Suite(.timeLimit(.minutes(3)))
struct GameFolderFollowerTests {
    @Test func theFoldersAreReadWhenTheyChangeAndNotForWhatTheHostWrites() async throws {
        let fixture = try HostFixture()
        defer { fixture.cleanUp() }
        let home = fixture.root.appending(path: "home"), first = fixture.root.appending(path: "first"), second = fixture.root.appending(path: "second")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try fixture.file("Broken.nsp", TestEngine.unreadable, in: first)
        try fixture.file("Puzzle.nsp", "0100000000010000 base 0", in: second)
        let settings = StoredFile<LocalHostSettings>(home.appending(path: "settings.json"))
        try settings.change(from: LocalHostSettings()) { $0.gameFolders = [GameFolderList.normalized(first.path)] }

        let fake = FakeBurrow(.fresh("Studio Mac"))
        try await fake.burrow.data.register(DataKinds.all)
        let server = BuildHostServer(service: fixture.host, burrow: fake.burrow, incoming: home.appending(path: "incoming"), ownerFile: home.appending(path: "owner.json"))
        let reportFile = home.appending(path: HostReport.fileName)
        let places = HostPlaces(home: home, output: fixture.root)
        let engines = EngineSetups(home: home, output: fixture.root, keys: nil, tools: HostTools(caches: home))
        let following = Task { await GameFolderFollower(service: fixture.host, server: server, places: places, engines: engines, report: ReportFile(url: reportFile), settings: settings).run([]) }

        func folders() -> [GameFolderReport] {
            (try? JSONDecoder().decode(HostReport.self, from: Data(contentsOf: reportFile)))?.folders ?? []
        }
        func check() async throws {
            try await eventually(within: .seconds(60)) { folders().first?.problem == .damagedFile }
            try await Task.sleep(for: .seconds(2))
            #expect(fixture.engine.described.count < 5, "every look tries the broken file again, and looks that lead to looks are many")

            try settings.change(from: LocalHostSettings()) { $0.gameFolders.append(GameFolderList.normalized(second.path)) }
            try await eventually(within: .seconds(60)) { folders().last?.games == 1 }
            try fixture.file("Racer.nsp", "0100000000020000 base 0", in: second)
            try await eventually(within: .seconds(60)) { folders().last?.games == 2 }

            _ = await fixture.host.use([EngineSetup(builder: fixture.engine, versions: [EngineVersion(name: "1.0", commit: "abc1234")], missing: .consoleKeysNeeded)])
            try await eventually(within: .seconds(60)) { folders().allSatisfy { $0.problem == .consoleKeysNeeded } }
        }
        let outcome: Result<Void, any Error>
        do { outcome = .success(try await check()) } catch { outcome = .failure(error) }
        // A host whose builds folder goes away ends its process, and this one's goes with the fixture.
        following.cancel()
        await following.value
        try outcome.get()
    }
}
#endif
