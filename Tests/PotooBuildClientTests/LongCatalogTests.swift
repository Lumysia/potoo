import BurrowCore
import BurrowFake
import Foundation
@testable import PotooBuildClient
import PotooBurrow
import PotooInterface
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LongCatalogTests {
    let fake = FakeBurrow(.fresh("Player"))
    let folder = FileManager.default.temporaryDirectory.appending(path: "catalogs-\(UUID().uuidString)")
    let host: BurrowCore.PersonID

    init() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fake.fileRoots[AppFolder.catalogs.rawValue] = folder
        try await fake.burrow.data.register(DataKinds.all)
        host = fake.requestFriendship(from: Profile(name: "Studio Mac"))
        try await fake.burrow.friends.accept(host)
    }

    var hostID: PotooInterface.PersonID { PotooInterface.PersonID(host.description) }

    func client() async -> BurrowBuildClient {
        let client = BurrowBuildClient(roots: [AppFolder.catalogs.rawValue: folder])
        await client.connect(fake.burrow)
        return client
    }

    @discardableResult
    func fromHost(_ name: LocalizedText, published: TimeInterval) async throws -> FileRef {
        let catalog = HostCatalog(games: [HostGame(title: "0100000000010000", name: name, base: "base", versions: [HostGame.Version(update: nil, number: 0)])], engine: "nxnative", engineCommit: "abc1234", targets: [], published: Date(timeIntervalSince1970: published))
        let source = FileManager.default.temporaryDirectory.appending(path: "sent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: source) }
        try Wire.encode(catalog).write(to: source)
        let file = try await fake.burrow.files.add(.copy(source), readers: .messageReaders)
        let message = try LongHostCatalog(offer: catalog.offer, published: catalog.published)
        let attachment = AttachmentDraft(source: .copy(source), name: "catalog.json", mediaType: "application/json").attachment(file: file, original: nil)
        fake.receive(.app(AppPayload(kind: KindName(LongHostCatalog.descriptor.name), version: LongHostCatalog.descriptor.version, bytes: try message.encoded())), from: host, attachments: [attachment])
        return file
    }

    @Test func aHostWithALongCatalogListsItsGamesAlsoAfterARestartWithoutTheHost() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = await client()
        let file = try await fromHost("Puzzle Game", published: 1000)
        try await eventually { await first.catalog(of: hostID)?.games.first?.name == "Puzzle Game" }
        #expect(await first.hosts().map(\.name) == ["Studio Mac"])

        await fake.burrow.files.stopOffering(file)
        let second = await client()
        try await eventually { await second.catalog(of: hostID)?.games.first?.name == "Puzzle Game" }
    }

    @Test func aNewerLongCatalogReplacesTheOneOnItsWay() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = await client()
        try await fromHost("Old Name", published: 1000)
        let newer = try await fromHost("New Name", published: 2000)
        try await eventually { await client.catalog(of: hostID) != nil }
        #expect(await client.catalog(of: hostID)?.games.first?.name == "New Name")
        try await eventually { await client.arrivingCatalogs.isEmpty }
        #expect(await client.catalog(of: hostID)?.games.first?.name == "New Name")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: BurrowBuildClient.name(of: newer, of: hostID)).path))
    }
}
