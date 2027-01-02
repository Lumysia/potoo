import BurrowCore
import BurrowFake
import Foundation
import GRDB
@testable import PotooBuildHost
import PotooBurrow
import PotooInterface
import Testing
@testable import PotooHostBurrow

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FriendFilesTests {
    let fixture: HostFixture
    let fake = FakeBurrow(.fresh("Studio Mac"))
    let friend: PersonID
    let server: BuildHostServer

    init() async throws {
        fixture = try HostFixture()
        try await fake.burrow.data.register(DataKinds.all)
        friend = fake.requestFriendship(from: Profile(name: "Player"))
        try await fake.burrow.friends.accept(friend)
        let incoming = fixture.root.appending(path: "incoming")
        fake.fileRoots[BuildHostServer.incomingRoot] = incoming
        server = BuildHostServer(service: fixture.host, burrow: fake.burrow, incoming: incoming, ownerFile: fixture.root.appending(path: "owner.json"))
    }

    func send(_ request: BuildRequest, with file: URL, saying size: UInt64? = nil) async throws {
        let added = try await fake.burrow.files.add(.copy(file), readers: .messageReaders)
        let ref = FileRef(id: added.id, size: size ?? added.size)
        let content = MessageContent.app(AppPayload(kind: KindName(BuildRequest.descriptor.name), version: BuildRequest.descriptor.version, bytes: try request.encoded()))
        let attachment = BurrowCore.Attachment(file: ref, name: file.lastPathComponent, mediaType: "application/octet-stream")
        await server.handle(fake.receive(content, from: friend, attachments: [attachment]))
        await server.arrivals[request.id]?.task.value
        await fixture.host.waitUntilIdle()
    }

    func offered() async throws -> [HostGame] {
        try await fixture.host.catalog().games.map { game in
            var game = game
            game.next = nil
            return game
        }
    }

    @Test(arguments: [true, false])
    func aGameFileAFriendSendsNeverReachesTheCatalog(namedAsMod: Bool) async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Some Game.nsp", "0100000000010000 base 0")
        let offered = try await offered()
        let forged = try fixture.original("Update.nsp", "0100000000010000 update 9999999")
        let mods = namedAsMod ? [try Digest.sha256(ofFile: forged)] : []
        try await send(fixture.request(fixture.manifest(base: base, codeMods: mods)), with: forged)
        try await fixture.host.describeControl()

        #expect(try await self.offered() == offered)
        #expect(fixture.engine.builds.count == (namedAsMod ? 1 : 0))
        let kept = try FileManager.default.contentsOfDirectory(atPath: fixture.root.appending(path: "incoming").path)
        #expect(kept.isEmpty)
    }

    @Test func aModAFriendSendsIsBuiltIn() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Some Game.nsp", "0100000000010000 base 0")
        let mod = try fixture.original("fast.ips", "patch")
        try await send(fixture.request(fixture.manifest(base: base, codeMods: [try Digest.sha256(ofFile: mod)])), with: mod)
        let built = try #require(fixture.engine.builds.first?.codeMods.first)
        #expect(try FileManager.default.contentsOfDirectory(atPath: built.path) == ["fast.ips"])
    }

    @Test(arguments: [BuildRequest.largestAttachments + 1, .max])
    func filesLargerThanARequestMayBringAreRefusedUnfetched(size: UInt64) async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Some Game.nsp", "0100000000010000 base 0")
        let mod = try fixture.original("fast.ips", "patch")
        try await send(fixture.request(fixture.manifest(base: base, codeMods: [try Digest.sha256(ofFile: mod)])), with: mod, saying: size)
        #expect(try failures().map(\.code) == [Reason.tooLarge.code])
        #expect(fixture.engine.builds.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: "incoming").path))
    }

    @Test func filesCountTogetherTowardsTheLimit() throws {
        let half = BuildRequest.largestAttachments / 2
        try BuildRequest.checkAttachments([half, half])
        #expect(throws: Reason.self) { try BuildRequest.checkAttachments([half, half, 1]) }
    }

    @Test(arguments: ["base", "update", "dlc", "update as base"])
    func aPackageOfAnotherGameIsNotBuiltUnderThisOnesName(which: String) async throws {
        defer { fixture.cleanUp() }
        var manifest = fixture.manifest(base: try await fixture.source("Some Game.nsp", "0100000000010000 base 0"))
        switch which {
        case "base": manifest.base = try await fixture.source("Other Game.nsp", "0100000000020000 base 0")
        case "update": manifest.update = try await fixture.source("Other Update.nsp", "0100000000020000 update 65536")
        case "dlc": manifest.dlc = [try await fixture.source("Other Extra.nsp", "0100000000020000 dlc 0")]
        default: manifest.base = try await fixture.source("Some Update.nsp", "0100000000010000 update 65536")
        }
        try await fixture.host.receive(fixture.request(manifest), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.isEmpty)
        #expect(try failures().map(\.code) == [Reason.malformed.code])
    }

    func failures() throws -> [Reason] {
        fixture.transport.messages(BuildFinished.self).compactMap { answer in
            guard case .failed(_, _, let reason) = answer.result else { return nil }
            return reason
        }
    }

    @Test func aModIsNotBuiltAsTheGame() async throws {
        defer { fixture.cleanUp() }
        let forged = try await fixture.codeMod("Some Game.nsp", "0100000000010000 base 0")
        try await fixture.host.receive(fixture.request(fixture.manifest(base: forged)), from: "alice")
        await fixture.host.waitUntilIdle()
        #expect(fixture.engine.builds.isEmpty)
    }

    @Test func aModKeptByAnOlderHostIsStillBuiltIn() async throws {
        defer { fixture.cleanUp() }
        let base = try await fixture.source("Some Game.nsp", "0100000000010000 base 0")
        let mod = Digest.sha256(of: Data("patch".utf8))
        let layout = HostLayout(root: fixture.root, home: fixture.root)
        let older = HostLayout(root: fixture.root.appending(path: "older"), home: layout.root)
        #expect(try older.sources.add(try fixture.original("fast.ips", "patch")) == mod)
        let queue = try DatabaseQueue(path: older.database.path)
        try HostDatabase.migrator.migrate(queue, upTo: "buildhost.outbox")
        try await queue.write { db in
            try db.execute(sql: "INSERT INTO source (digest, size, name, importedAt) VALUES (?, 5, 'fast.ips', ?)", arguments: [mod.rawValue, Date()])
        }
        #expect(try older.sources.add(try fixture.original("Some Game.nsp", "0100000000010000 base 0")) == base)
        let updated = try BuildService(layout: older, engines: [fixture.setup], transport: fixture.transport)
        try await updated.receive(fixture.request(fixture.manifest(base: base, codeMods: [mod])), from: "alice")
        await updated.waitUntilIdle()
        #expect(fixture.engine.builds.first?.codeMods.count == 1)
    }

    @Test func aGameSentAsAModFirstIsStillReadFromTheGameFolder() async throws {
        defer { fixture.cleanUp() }
        _ = try await fixture.codeMod("Some Game.nsp", "0100000000010000 base 0")
        let games = fixture.root.appending(path: "games")
        try fixture.file("Some Game.nsp", "0100000000010000 base 0", in: games)
        try await fixture.host.scan([games])
        #expect(try await fixture.host.catalog().games.map(\.title) == ["0100000000010000"])
    }
}
