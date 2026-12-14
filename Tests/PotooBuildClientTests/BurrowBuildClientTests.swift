import BurrowCore
import BurrowFake
import Foundation
import PotooBuildClient
import PotooInterface
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BurrowBuildClientTests {
    let fake = FakeBurrow(.fresh("Player"))
    let host: BurrowCore.PersonID
    let client = BurrowBuildClient(roots: [:])

    init() async throws {
        host = fake.requestFriendship(from: Profile(name: "Studio Mac"))
        try await fake.burrow.friends.accept(host)
    }

    var hostID: PotooInterface.PersonID { PotooInterface.PersonID(host.description) }

    func fromHost<Kind: PotooInterface.DataKind>(_ message: Kind) throws {
        fake.receive(.app(AppPayload(kind: KindName(Kind.descriptor.name), version: Kind.descriptor.version, bytes: try message.encoded())), from: host)
    }

    func catalog(published: Date = Date()) -> HostCatalog {
        HostCatalog(games: [HostGame(title: "0100000000010000", name: "Puzzle Game", base: "base", versions: [HostGame.Version(update: nil, label: "v0")])], engine: "nxnative", engineCommit: "abc1234", targets: [], published: published)
    }

    func request() -> BuildRequest {
        BuildRequest(manifest: BuildManifest(title: "0100000000010000", engine: "nxnative", engineCommit: "abc1234", target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "base"), device: DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "applegpu_g17p"))
    }

    @Test func aFriendWhoSentACatalogIsAHost() async throws {
        await client.connect(fake.burrow)
        #expect(await client.hosts().isEmpty)
        try fromHost(catalog())
        try await eventually { await client.catalog(of: hostID) != nil }
        let hosts = await client.hosts()
        #expect(hosts.map(\.id) == [hostID])
        #expect(hosts.first?.name == "Studio Mac")
        #expect(await client.catalog(of: hostID)?.games.first?.name == "Puzzle Game")
    }

    @Test func aRequestGoesToTheHostsConversationAndItsAnswersReplay() async throws {
        await client.connect(fake.burrow)
        let request = request()
        try await client.submit(request, to: hostID, attachments: [])
        let sent = await fake.burrow.conversations.open(.pair(host)).messages.compactMap { message -> AppPayload? in
            guard case .app(let payload) = message.content else { return nil }
            return payload
        }
        #expect(sent.map(\.kind.rawValue) == [BuildRequest.descriptor.name])
        #expect(try BuildRequest.decoded(from: sent[0].bytes, version: sent[0].version).id == request.id)

        let accepted = BuildAccepted(request: request.id, job: "job", steps: [])
        try fromHost(accepted)
        try fromHost(BuildFinished(request: request.id, result: .failed(step: "pack", logTail: ["no space"], reason: .notEnoughSpace)))
        var updates: [BuildUpdate] = []
        for await update in client.updates(of: request.id) { updates.append(update) }
        #expect(updates == [.accepted(accepted), .finished(.failed(step: "pack", logTail: ["no space"], reason: .notEnoughSpace))])
    }

    @Test func aClientStartedLaterReadsWhatTheHostAlreadySent() async throws {
        let request = request()
        try fromHost(catalog())
        try fromHost(BuildFinished(request: request.id, result: .failed(step: "pack", logTail: [], reason: .notEnoughSpace)))
        try fromHost(PipelineFailed(request: request.id, reason: .unsupported))
        await client.connect(fake.burrow)

        #expect(await client.hosts().map(\.id) == [hostID])
        var updates: [BuildUpdate] = []
        for await update in client.updates(of: request.id) { updates.append(update) }
        #expect(updates == [.finished(.failed(step: "pack", logTail: [], reason: .notEnoughSpace))])
        var pipelines = client.pipelineUpdates().makeAsyncIterator()
        #expect(await pipelines.next() == .failed(request: request.id, reason: .unsupported))
    }

    @Test func anOlderCatalogDoesNotReplaceANewerOne() async throws {
        await client.connect(fake.burrow)
        let newer = catalog(published: Date(timeIntervalSince1970: 2000))
        var older = catalog(published: Date(timeIntervalSince1970: 1000))
        older.engineCommit = "old"
        try fromHost(newer)
        try await eventually { await client.catalog(of: hostID) != nil }
        try fromHost(older)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await client.catalog(of: hostID)?.engineCommit == "abc1234")
    }
}

func eventually(_ condition: @escaping () async -> Bool) async throws {
    for _ in 0..<200 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("condition never held")
}
