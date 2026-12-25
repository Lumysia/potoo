import BurrowCore
import BurrowFake
import Foundation
import GRDB
@testable import PotooAssembly
import PotooBuildClient
import PotooBuildFolder
import PotooBurrow
import PotooFakes
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooTestSupport
import Synchronization
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DeviceDownloadsTests {
    static let title: TitleID = "0100000000010000"
    static let ana: PlayerID = "ana"
    static let ben: PlayerID = "ben"

    let anasBurrow = FakeBurrow(.fresh("Ana"))
    let bensBurrow = FakeBurrow(.fresh("Ben"))
    let host: PersonID
    let storage = FakeStorage()
    let installer: GameInstaller
    let clients: BuildClients
    let downloads: DeviceDownloads
    let fetches = Fetches()

    final class Fetches: Sendable {
        private let count = Mutex(0)

        var started: Int { count.withLock { $0 } }
        func start() { count.withLock { $0 += 1 } }
    }

    init() async throws {
        let device = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26, 2), gpuArchitecture: "apple9")
        let engine = FakeEngineRuntime(device: device.id)
        let storage = storage, fetches = fetches
        let roots = Dictionary(uniqueKeysWithValues: AppFolder.allCases.map { ($0.rawValue, storage.folder($0)) })
        host = anasBurrow.requestFriendship(from: Profile(name: "Studio"))
        try await anasBurrow.burrow.friends.accept(host)
        for fake in [anasBurrow, bensBurrow] {
            fake.fileRoots = roots
            try await fake.burrow.data.register(DataKinds.all)
        }
        let games = try HomeMenu(try DatabaseQueue())
        let game = HostGame(title: Self.title, name: "Puzzle Game", base: "base", versions: [HostGame.Version(update: nil, number: 0, engines: ["fake": [.iPhone, .iPad, .mac]])])
        try await games.add(game, from: PersonRef(host))
        try await games.choose(PlayChoice(title: Self.title, host: PersonRef(host), base: "base", chosen: Date(timeIntervalSince1970: 1_000)))
        let folders = try FolderBuildClient(folder: storage.root.appending(path: "Builds"), state: storage.root.appending(path: "requests.json"))
        clients = BuildClients(folders: folders) {
            BurrowBuildClient(roots: roots) { _ in
                fetches.start()
                return AsyncStream { $0.finish() }
            }
        }
        installer = try GameInstaller(
            database: try DatabaseQueue(), device: device, library: games, client: clients,
            engines: try EngineRegistry([EngineDescriptor(id: engine.engine, name: "Fake engine", runtime: engine)]),
            storage: storage, workshopKinds: try Registry(WorkshopKind.standard)
        )
        downloads = DeviceDownloads(clients: clients, installer: installer)
        try say(HostCatalog(games: [game], engines: [EngineOffer(traits: FakeSamples.engine, versions: [EngineVersion(name: "1.0", commit: "c1")], current: "c1")], published: Date()))
    }

    func say<Kind: PotooInterface.DataKind>(_ message: Kind) throws {
        anasBurrow.receive(.app(AppPayload(kind: KindName(Kind.descriptor.name), version: Kind.descriptor.version, bytes: try message.encoded())), from: host)
    }

    @discardableResult
    func play(as player: PlayerID, on fake: FakeBurrow) async -> Burrow? {
        let kept = await downloads.enter(player)
        await downloads.connect(kept ?? fake.burrow, of: player)
        return kept
    }

    func anaAsks() async throws -> BuildRequestID {
        await play(as: Self.ana, on: anasBurrow)
        try await eventually { await clients.catalog(of: PersonRef(host)) != nil }
        try await installer.prepare(Self.title, on: nil)
        let asked = KindName(BuildRequest.descriptor.name)
        try await eventually { try await !anasBurrow.burrow.conversations.messages(of: [asked], in: .pair(host)).isEmpty }
        return try #require(await installer.requestsUnderWay().first)
    }

    func hostAnswers(_ request: BuildRequestID, bytes: Int = 1_000) async throws {
        let file = storage.root.appending(path: "built")
        try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: file)
        let stored = try await anasBurrow.burrow.files.add(.copy(file), readers: .ownDevices)
        let artifact = ArtifactManifest(engine: "fake", engineCommit: "c1", title: Self.title, gameBuild: "b1", buildKey: "fake:k", chunks: [Chunk(role: .code, digest: Digest(stored.id.description), size: Int64(bytes))])
        try say(BuildFinished(request: request, result: .built(artifact)))
    }

    func isInstalled() async -> Bool {
        await installer.state(of: Self.title).current != nil
    }

    func waitsForADirectPath() async -> Bool {
        guard case .downloading(let progress) = await installer.state(of: Self.title).preparation else { return false }
        return progress.waiting?.kind == .directPath
    }

    @Test func aDownloadGoesOnWhileAnotherPlayerPlaysAndThenItsBurrowCloses() async throws {
        let closed = Mutex(false)
        let events = anasBurrow.burrow.events()
        let watching = Task { for await _ in events {}; closed.withLock { $0 = true } }
        defer { watching.cancel() }
        anasBurrow.setFilesOnlyByRelay(true)
        let request = try await anaAsks()
        try await hostAnswers(request, bytes: 33 * 1024 * 1024)
        try await eventually { await waitsForADirectPath() }

        await downloads.leave(Self.ana, keepingDownloads: true)
        await play(as: Self.ben, on: bensBurrow)
        #expect(await waitsForADirectPath())
        #expect(await clients.hosts().isEmpty, "a player sees only their own hosts")
        #expect(!closed.withLock { $0 })

        await installer.allowRelay(Self.title)
        try await eventually { await isInstalled() }
        #expect(await installer.state(of: Self.title).current?.request == request)
        try await eventually { closed.withLock { $0 } }
        #expect(await clients.playersStaying.isEmpty)
        #expect(fetches.started == 1, "the download never stopped")
        await downloads.stop()
    }

    @Test func aBuildFinishesForAPlayerWhoLeft() async throws {
        let request = try await anaAsks()
        await downloads.leave(Self.ana, keepingDownloads: true)
        await play(as: Self.ben, on: bensBurrow)
        try await hostAnswers(request)
        try await eventually { await isInstalled() }
        try await eventually { await clients.playersStaying.isEmpty }
        await downloads.stop()
    }

    @Test func aPlayerWhoComesBackGetsTheBurrowStillOpen() async throws {
        let request = try await anaAsks()
        await downloads.leave(Self.ana, keepingDownloads: true)
        await play(as: Self.ben, on: bensBurrow)
        await downloads.leave(Self.ben, keepingDownloads: true)
        #expect(await clients.playersStaying == [Self.ana])
        #expect(await play(as: Self.ana, on: anasBurrow) === anasBurrow.burrow)
        #expect(await clients.playersStaying.isEmpty)
        #expect(await clients.hosts().map(\.id) == [PersonRef(host)])
        try await hostAnswers(request)
        try await eventually { await isInstalled() }
        await downloads.stop()
    }

    @Test func aPlayerSignedOutKeepsNothingOpenAndTheirDownloadWaitsForThem() async throws {
        let request = try await anaAsks()
        await downloads.leave(Self.ana, keepingDownloads: false)
        #expect(await clients.playersStaying.isEmpty)
        await play(as: Self.ben, on: bensBurrow)
        try await hostAnswers(request)
        #expect(await !isInstalled())
        await downloads.leave(Self.ben, keepingDownloads: true)
        #expect(await clients.playersStaying.isEmpty, "nothing Ben asked for is under way")
        await play(as: Self.ana, on: anasBurrow)
        try await eventually { await isInstalled() }
        await downloads.stop()
    }

    @Test func forgettingAPlayerWhoLeftClosesTheirBurrow() async throws {
        _ = try await anaAsks()
        await downloads.leave(Self.ana, keepingDownloads: true)
        await play(as: Self.ben, on: bensBurrow)
        await downloads.end(Self.ana)
        #expect(await clients.playersStaying.isEmpty)
        await downloads.stop()
    }

    @Test func cancellingWhatAPlayerWhoLeftAskedForTellsTheHostAndClosesTheirBurrow() async throws {
        _ = try await anaAsks()
        await downloads.leave(Self.ana, keepingDownloads: true)
        await play(as: Self.ben, on: bensBurrow)
        await installer.cancel(Self.title)
        let cancels = KindName(BuildCancel.descriptor.name)
        #expect(try await anasBurrow.burrow.conversations.messages(of: [cancels], in: .pair(host)).count == 1)
        try await eventually { await clients.playersStaying.isEmpty }
        await downloads.stop()
    }
}
