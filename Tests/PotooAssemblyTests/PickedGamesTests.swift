import Foundation
import GRDB
@testable import PotooAssembly
import PotooBuildClient
import PotooBuildFolder
import PotooFakes
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PickedGamesTests {
    private struct Phone {
        let picked: PickedGames
        let clients: BuildClients
        let games: HomeMenu
        let installer: GameInstaller

        init(_ storage: FakeStorage) throws {
            let root = storage.root
            let device = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26, 2), gpuArchitecture: "apple9")
            let library = try DatabaseQueue(path: root.appending(path: "library.sqlite").path), installs = try DatabaseQueue(path: root.appending(path: "installs.sqlite").path)
            let installed = InstalledBuilds(database: installs, storage: storage, device: device)
            let engine = FakeEngineRuntime(device: device.id)
            games = try HomeMenu(library)
            picked = PickedGames(folder: root.appending(path: "Picked"), preparers: [FakeGamePreparer()], device: device) { title async throws(Reason) in try await installed.current(of: title) }
            clients = BuildClients(onDevice: [picked], asksFriends: false) { BurrowBuildClient(roots: [:]) { _ in AsyncStream { $0.finish() } } }
            installer = try GameInstaller(
                database: installs, device: device, library: games, client: clients,
                engines: try EngineRegistry([EngineDescriptor(id: engine.engine, name: "Fake engine", runtime: engine)]), takesDownloadedCode: false,
                storage: storage, workshopKinds: try Registry(WorkshopKind.standard)
            )
        }

        func add(_ files: [URL]) async throws -> HostGame {
            let host = try await picked.add(files)
            let game = try #require(await clients.catalog(of: host)?.games.first)
            try await games.add(game, from: host)
            try await games.choose(PlayChoice(title: game.title, host: host, base: game.base, update: game.versions[0].update, dlc: game.dlc.map(\.digest), chosen: Date()))
            try await installer.prepare(game.title, on: nil)
            return game
        }

        func installed(_ title: TitleID, chunks: Int) async throws -> InstalledBuild {
            let installer = installer
            try await eventually { await installer.state(of: title).current?.artifact.chunks.count == chunks }
            return try #require(await installer.state(of: title).current)
        }
    }

    private let storage = FakeStorage()
    private var root: URL { storage.root }
    private let title: TitleID = "ULUS10000"

    private func file(_ kind: String, version: Int64 = 100, name: String, of title: TitleID? = nil) throws -> URL {
        try FakeGamePreparer.write(title ?? self.title, kind, version: version, name: name, in: root.appending(path: "Files"))
    }

    private func waiting() throws -> Int {
        let folder = root.appending(path: "Picked")
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).reduce(0) { count, name in
            let build = BuildFolder(url: folder.appending(path: name, directoryHint: .isDirectory))
            let index = try build.read()
            let covers = Set(index.catalog.games[0].images.map(\.digest))
            return try count + index.builds[0].artifact.chunks.map(\.digest).filter { !covers.contains($0) }.count { FileManager.default.fileExists(atPath: try build.chunk($0).path) }
        }
    }

    @Test func aPickedGameInstallsAndALaterUpdateJoinsIt() async throws {
        let phone = try Phone(storage)
        let game = try await phone.add([try file("game", name: "Tiles")])
        #expect(game.name == "Tiles")
        _ = try await phone.installed(title, chunks: 1)
        #expect(await phone.clients.hosts().isEmpty)

        let both = try await phone.add([try file("update", version: 101, name: "Patch"), try file("add-on", name: "Boards")])
        #expect(both.name == "Tiles")
        #expect(both.base == game.base)
        #expect(both.covers == game.covers)
        let cover = try #require(both.covers["en"])
        let kept = root.appending(path: "cover")
        #expect(both.versions.map(\.number) == [101])
        #expect(both.dlc.map(\.name) == ["Boards"])
        let build = try await phone.installed(title, chunks: 3)
        #expect(build.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        try await eventually { try waiting() == 0 }
        try await phone.clients.fetchCover(cover, from: try #require(await phone.games.choice(for: title)).host, to: kept)
        #expect(try String(contentsOf: kept, encoding: .utf8) == "cover of Tiles")
    }

    @Test func anInstallCutShortGoesOnAfterARestart() async throws {
        let before = try Phone(storage)
        let host = try await before.picked.add([try file("game", name: "Tiles"), try file("update", version: 101, name: "Patch")])
        let request = BuildRequest(manifest: try BuildFolder(url: root.appending(path: "Picked/\(#require(host.pickedFilesID))")).read().builds[0].manifest, device: DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26, 2), gpuArchitecture: "apple9"))
        try await before.picked.submit(request, to: host, attachments: [])

        let again = try Phone(storage)
        #expect(await again.picked.hasAsked(request.id))
        var answers: [BuildUpdate] = []
        for await update in again.clients.updates(of: request, from: host) { answers.append(update) }
        guard case .finished(.built(let artifact)) = answers.last else { Issue.record("not built"); return }
        try await again.clients.fetch(artifact.chunks[1], of: request.id, to: root.appending(path: "chunk")) { _ in }

        try await again.clients.cancel(request.id)
        await #expect(throws: Reason.gameFileNeeded) { try await again.clients.fetch(artifact.chunks[1], of: request.id, to: root.appending(path: "chunk")) { _ in } }
    }

    @Test func whatNobodyInstalledIsGoneAfterARestart() async throws {
        let host = try await Phone(storage).picked.add([try file("game", name: "Tiles")])
        #expect(await (try Phone(storage)).clients.catalog(of: host) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Picked").path).isEmpty)
    }

    @Test func aDeletedGameAsksForItsFileAgain() async throws {
        let phone = try Phone(storage)
        _ = try await phone.add([try file("game", name: "Tiles")])
        _ = try await phone.installed(title, chunks: 1)
        try await eventually { try waiting() == 0 }
        try await phone.installer.delete(title)
        let update = try file("update", version: 101, name: "Patch")
        await #expect(throws: Reason.gameFileNeedsGame.with(["file": update.lastPathComponent])) { try await phone.picked.add([update]) }

        try await phone.installer.prepare(title, on: nil)
        let installer = phone.installer, title = title
        try await eventually { if case .failed(let reason) = await installer.state(of: title).preparation { reason.code == Reason.gameFileNeeded.code } else { false } }
    }

    @Test func filesThatMakeNoGameAreNamed() async throws {
        let phone = try Phone(storage)
        let tiles = try file("game", name: "Tiles"), other = try file("update", name: "Kites", of: "ULUS10001")
        let text = root.appending(path: "Files/notes.txt"), broken = root.appending(path: "Files/broken.game")
        for file in [text, broken] { try Data("notes".utf8).write(to: file) }
        await #expect(throws: Reason.gameFilesApart.with(["file": other.lastPathComponent])) { try await phone.picked.add([tiles, other]) }
        await #expect(throws: Reason.gameFileUnknown.with(["file": "notes.txt"])) { try await phone.picked.add([tiles, text]) }
        await #expect(throws: Reason.gameFileUnknown.with(["file": "broken.game"])) { try await phone.picked.add([broken]) }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Picked").path))
    }
}
