import BurrowCore
import BurrowFake
import Foundation
@testable import PotooAssembly
@testable import PotooBuildClient
import PotooBuildFolder
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1)))
struct BuildClientsTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "build-clients-\(UUID().uuidString)")
    private let device = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "applegpu_g17p")

    private func clients() throws -> BuildClients {
        BuildClients(onDevice: [try FolderBuildClient(folder: root.appending(path: "Builds"), state: root.appending(path: "requests.json"))], asksFriends: true) {
            BurrowBuildClient(roots: [:]) { _ in AsyncStream { $0.finish() } }
        }
    }

    @MainActor @Test(arguments: [true, false]) func aFriendWhoHostsBuildsIsOnlyAskedWhereTheCopyUsesHosts(_ asksFriends: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeBurrow()
        let host = fake.requestFriendship(from: Profile(name: "Studio"))
        try await fake.burrow.friends.accept(host)
        try await fake.burrow.data.register(DataKinds.all)
        let catalog = HostCatalog(games: [], engines: [], published: Date(timeIntervalSince1970: 1000))
        fake.receive(.app(AppPayload(kind: KindName(HostCatalog.descriptor.name), version: HostCatalog.descriptor.version, bytes: try catalog.encoded())), from: host)
        let made = Mutex<[BurrowBuildClient]>([])
        let clients = BuildClients(onDevice: [try FolderBuildClient(folder: root.appending(path: "Builds"), state: root.appending(path: "requests.json"))], asksFriends: asksFriends) {
            let client = BurrowBuildClient(roots: [:]) { _ in AsyncStream { $0.finish() } }
            made.withLock { $0.append(client) }
            return client
        }
        _ = await clients.enter("first")
        #expect(await clients.connect(fake.burrow, of: "first"))
        let client = try #require(made.withLock { $0.last })
        #expect(await client.known.contains(PersonRef(host)) == asksFriends)
        guard !asksFriends else { return }
        let destination = root.appending(path: "cover")
        await #expect(throws: Reason.noEngineForDevice) {
            try await clients.fetchCover(CoverImage(digest: Digest("sha256:cover"), size: 1), from: PersonRef(host), to: destination)
        }
        await clients.leave(stayingOpen: false)
    }

    @Test func aFolderAnswersARequestItNoLongerRemembers() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = BuildTarget(platform: .iOS, minimumOS: OSVersion(26))
        let manifest = BuildManifest(title: "0100000000001000", engine: "nxnative", engineCommit: "c1", target: target, base: "base", update: nil)
        let artifact = ArtifactManifest(engine: "nxnative", engineCommit: "c1", title: manifest.title, gameBuild: "g", buildKey: "k", chunks: [])
        let folder = BuildFolder(url: root.appending(path: "Builds/Desk"))
        let catalog = HostCatalog(games: [HostGame(title: manifest.title, name: "Tiles", base: "base", versions: [])], engines: [EngineOffer(traits: EngineTraits(engine: "nxnative", name: "nxnative", targets: [EngineTarget(device: .iPhone, minimumOS: OSVersion(26))], buildsOn: [.macOS]), versions: [EngineVersion(name: "1.0", commit: "c1")], current: "c1")], published: Date())
        try folder.add(BuildFolder.Build(manifest: manifest, artifact: artifact, pipelines: []), host: "Desk", catalog: catalog) { digest throws(Reason) in throw .notFound }
        let request = BuildRequest(manifest: manifest, device: device)
        let host = try #require(await clients().hosts().first).id
        try await clients().submit(request, to: host, attachments: [])
        try FileManager.default.removeItem(at: root.appending(path: "requests.json"))

        var answers: [BuildUpdate] = []
        for await update in try clients().updates(of: request, from: host) { answers.append(update) }
        #expect(answers == [.finished(.built(artifact))])

        try FileManager.default.removeItem(at: folder.url)
        answers = []
        for await update in try clients().updates(of: request, from: host) { answers.append(update) }
        #expect(answers == [.finished(.failed(step: "build folder", logTail: [], reason: .unknownHost))])
        await #expect(throws: Reason.unknownHost) {
            try await clients().submit(request, to: host, attachments: [])
        }
    }

    private func catalog(_ name: String, published: TimeInterval) -> HostCatalog {
        HostCatalog(games: [HostGame(title: "0100000000001000", name: LocalizedText(stringLiteral: name), base: "base", versions: [])], engines: [], published: Date(timeIntervalSince1970: published))
    }

    @Test @MainActor func aCatalogHeardWhileAnotherPlayerWasOnHoldsUntilANewerOfferArrives() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let made = Mutex<[BurrowBuildClient]>([])
        let clients = BuildClients(onDevice: [try FolderBuildClient(folder: root.appending(path: "Builds"), state: root.appending(path: "requests.json"))], asksFriends: true) {
            let client = BurrowBuildClient(roots: [:]) { _ in AsyncStream { $0.finish() } }
            made.withLock { $0.append(client) }
            return client
        }
        let fake = FakeBurrow(.fresh("Player"))
        let host = fake.requestFriendship(from: Profile(name: "Studio Mac"))
        let other = fake.requestFriendship(from: Profile(name: "Den PC"))
        let announced = Mutex<[PersonRef]>([])
        let changes = clients.changes()
        let recording = Task {
            for await change in changes {
                if case .catalog(let host) = change { announced.withLock { $0.append(host) } }
            }
        }
        defer { recording.cancel() }

        _ = await clients.enter("first")
        let first = try #require(made.withLock { $0.last })
        await first.take(catalog("Tiles", published: 2000), from: host)
        try await eventually { announced.withLock { $0.count } == 1 }
        await clients.leave(stayingOpen: false)

        _ = await clients.enter("second")
        let second = try #require(made.withLock { $0.last })
        await second.take(catalog("Old Tiles", published: 1000), from: host)
        #expect(await clients.catalog(of: PersonRef(host))?.published == Date(timeIntervalSince1970: 2000))
        await second.take(catalog("Tiles", published: 3000), from: host)
        await second.take(catalog("New Tiles", published: 4000), from: host)
        await second.take(catalog("Blocks", published: 4000), from: other)
        try await eventually { announced.withLock { $0.last } == PersonRef(other) }
        #expect(announced.withLock { $0 } == [PersonRef(host), PersonRef(host), PersonRef(other)])
        #expect(await clients.catalog(of: PersonRef(host))?.games.first?.name == "New Tiles")
    }
}
