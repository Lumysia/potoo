import BurrowCore
import BurrowFake
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooHostBurrow

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BuildHostServerTests {
    let temporary = TemporaryFolder("host-server")
    var root: URL { temporary.url }
    let fake = FakeBurrow(.fresh("Studio Mac"))
    let friend: PersonID
    let service: BuildService
    let server: BuildHostServer

    init() async throws {
        let root = temporary.url
        let layout = HostLayout(root: root, home: root)
        let incoming = root.appending(path: BuildHostServer.incomingRoot)
        fake.fileRoots = BurrowHostTransport.fileRoots(layout).merging([BuildHostServer.incomingRoot: incoming]) { $1 }
        try await fake.burrow.data.register(DataKinds.all)
        friend = fake.requestFriendship(from: Profile(name: "Player"))
        try await fake.burrow.friends.accept(friend)
        service = try BuildService(layout: layout, engines: [EngineSetup(builder: FailingEngine(), versions: [EngineVersion(name: "1.0", commit: "abc1234")])], transport: BurrowHostTransport(burrow: fake.burrow, layout: layout))
        server = BuildHostServer(service: service, burrow: fake.burrow, incoming: incoming, ownerFile: root.appending(path: "owner.json"))
    }

    func request(mods: [Digest] = [], engineCommit: String = "abc1234") -> BuildRequest {
        BuildRequest(manifest: BuildManifest(title: "0100000000010000", engine: "test-engine", engineCommit: engineCommit, target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "base", codeMods: mods), device: DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "applegpu_g17p"))
    }

    func send<Kind: PotooInterface.DataKind>(_ message: Kind, with attachments: [BurrowCore.Attachment] = []) throws {
        fake.receive(.app(AppPayload(kind: KindName(Kind.descriptor.name), version: Kind.descriptor.version, bytes: try message.encoded())), from: friend, attachments: attachments)
    }

    func mod(_ contents: String, isReachable: Bool = true) async throws -> (digest: Digest, attachment: BurrowCore.Attachment) {
        let file = root.appending(path: "mod-\(UUID().uuidString)")
        try Data(contents.utf8).write(to: file)
        let stored = try await fake.burrow.files.add(.copy(file), readers: .messageReaders)
        if !isReachable { await fake.burrow.files.stopOffering(stored) }
        return (try Digest.sha256(ofFile: file), BurrowCore.Attachment(file: stored, name: "mod.ips", mediaType: "application/octet-stream"))
    }

    func answers<Kind: PotooInterface.DataKind>(_ kind: Kind.Type) async throws -> [Kind] {
        try await fake.burrow.conversations.messages(of: [KindName(Kind.descriptor.name)], in: .pair(friend)).compactMap { message in
            guard message.sender != friend, case .app(let payload) = message.content, payload.kind.rawValue == Kind.descriptor.name else { return nil }
            return try Kind.decoded(from: payload.bytes, version: payload.version)
        }
    }

    @Test func aHostThatIsRemovedEndsEveryFriendshipAndRequest() async throws {
        let asking = fake.requestFriendship(from: Profile(name: "Someone"))
        #expect(await HostFarewell(burrow: fake.burrow).say() == 2)
        let directory = fake.burrow.friends.directory
        #expect(directory.friends.isEmpty && directory.requests.isEmpty)
        #expect(directory.person(friend)?.relation != .friend && directory.person(asking)?.relation != .requestReceived)
    }

    func serving(_ body: () async throws -> Void) async throws {
        let run = Task { [server] in try await server.run(owner: nil) }
        try await body()
        run.cancel()
        _ = await run.result
    }

    func isAnswered(_ request: BuildRequest) async throws {
        try await eventually { try await answers(BuildFinished.self).contains { $0.request == request.id } }
    }

    @Test func aVersionTheHostDoesNotOfferIsRefused() async throws {
        try await serving {
            let asked = request(engineCommit: "0ld0001")
            try send(asked)
            try await isAnswered(asked)
            let answer = try await answers(BuildFinished.self).first { $0.request == asked.id }
            guard case .failed(_, _, let reason) = try #require(answer).result else { Issue.record("built"); return }
            #expect(reason == Reason.engineVersionNotOffered.with(["engine": "test-engine", "commit": "0ld0001"]))
        }
    }

    @Test func aStatusReachesDevicesHoweverLongTheStepHasRun() async throws {
        let transport = BurrowHostTransport(burrow: fake.burrow, layout: HostLayout(root: root, home: root))
        for elapsed in [Duration.zero, .milliseconds(1500), .seconds(9), .seconds(10), .seconds(18), .seconds(19), .seconds(28), .seconds(1411), .seconds(86_400 * 30)] {
            let progress = BuildProgress(job: "job", requests: [], step: BuildStep(name: "building", reused: false), stepIndex: 0, stepCount: 1, elapsed: elapsed, remaining: elapsed)
            try await transport.publish(HostStatus(freeBytes: .max, jobs: [progress]))
            var entries = fake.burrow.data.entries(of: StatusKind(HostStatus.self)).makeAsyncIterator()
            #expect(await entries.next()?.first?.value.jobs == [progress])
        }
    }

    @Test func aCatalogLongerThanAMessageGoesOutAsAFileAndOnlyOnce() async throws {
        let game = root.appending(path: "Some Game.nsp")
        try Data("game \(String(repeating: "a", count: HostCatalog.descriptor.maximumBytes))".utf8).write(to: game)
        _ = try await service.importSource(game)
        await server.catchUp(with: friend)
        let sent = try await fake.burrow.conversations.messages(of: [KindName(HostCatalog.descriptor.name), KindName(LongHostCatalog.descriptor.name)], in: .pair(friend))
        #expect(sent.count == 1)
        let attachment = try #require(sent.first?.attachments.first)
        let incoming = root.appending(path: BuildHostServer.incomingRoot)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        try await BuildHostServer.finish(fake.burrow.files.fetch(attachment.file, to: FileLocation(root: BuildHostServer.incomingRoot, path: "copy")))
        #expect(try await HostCatalog.decoded(from: Data(contentsOf: incoming.appending(path: "copy")), version: HostCatalog.descriptor.version).offer == service.catalog().offer)

        await BuildHostServer(service: service, burrow: fake.burrow, incoming: incoming, ownerFile: root.appending(path: "owner.json")).catchUp(with: friend)
        #expect(try await fake.burrow.conversations.messages(of: [KindName(HostCatalog.descriptor.name), KindName(LongHostCatalog.descriptor.name)], in: .pair(friend)).count == 1)
    }

    @Test func aRequestWhoseFilesAreStillComingHoldsUpNobodyElse() async throws {
        let mod = try await mod("patch")
        let slow = request(mods: [mod.digest])
        let quick = request()
        try await serving {
            try send(slow, with: [mod.attachment])
            try send(quick)
            try await isAnswered(slow)
        }
        #expect(try await answers(BuildAccepted.self).map(\.request) == [quick.id, slow.id])
    }

    @Test func aRequestWhoseFilesNeverCameIsRefusedOnceAndNotAgainAfterARestart() async throws {
        let mod = try await mod("patch", isReachable: false)
        let lost = request(mods: [mod.digest])
        try send(lost, with: [mod.attachment])
        try await serving { try await isAnswered(lost) }
        let later = request()
        try await serving {
            try send(later)
            try await isAnswered(later)
        }
        let refusals = try await answers(BuildFinished.self).filter { $0.request == lost.id }
        #expect(refusals.map(\.result) == [.failed(step: "receive", logTail: [], reason: .notFound)])
    }

    @Test func aFriendWhoHasTheCatalogIsNotSentItAgainAfterARestart() async throws {
        await server.catchUp(with: friend)
        let restarted = BuildHostServer(service: service, burrow: fake.burrow, incoming: root, ownerFile: root.appending(path: "owner.json"))
        await restarted.catchUp(with: friend)
        #expect(try await answers(HostCatalog.self).count == 1)
    }

    @Test func aRequestTakenBackWhileItsFilesComeIsNeverBuilt() async throws {
        let mod = try await mod("patch")
        let dropped = request(mods: [mod.digest])
        let next = request()
        try send(dropped, with: [mod.attachment])
        try send(BuildCancel(request: dropped.id))
        try send(next)
        try await serving { try await isAnswered(next) }
        #expect(try await service.knows(dropped.id))
        #expect(try await answers(BuildAccepted.self).map(\.request) == [next.id])
        #expect(try await answers(BuildFinished.self).map(\.request) == [next.id])
    }

    @Test func filesOfSomebodyNoLongerAFriendStopComing() async throws {
        let mod = try await mod("patch")
        let slow = request(mods: [mod.digest])
        let payload = AppPayload(kind: KindName(BuildRequest.descriptor.name), version: BuildRequest.descriptor.version, bytes: try slow.encoded())
        await server.handle(fake.receive(.app(payload), from: friend, attachments: [mod.attachment]))
        let arrival = try #require(await server.arrivals[slow.id])
        await server.stopArrivals(from: PersonRef(friend))
        await arrival.task.value
        #expect(await server.arrivals.isEmpty)
        #expect(try await !service.knows(slow.id))
        #expect(try await answers(BuildFinished.self).isEmpty)
    }
}

private struct FailingEngine: EngineBuilder {
    let traits = EngineTraits(engine: "test-engine", name: "Test Engine", targets: [EngineTarget(device: .iPhone, minimumOS: OSVersion(26))], buildsOn: [.current])
    let packageFormats: Set<PackageFormat> = [PackageFormat("nsp", endings: ["nsp"])]

    func isGame(_ application: URL) -> Bool { false }
    func isReady(_ commit: String) -> Bool { true }
    func prepare(_ commit: String) async throws(Reason) {}
    func remove(_ commit: String) async throws(Reason) {}
    func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain { Toolchain(["compiler": "1"]) }
    func compiler(at commit: String) async throws(Reason) -> Compiler? { nil }
    func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?] {
        files.map { file in
            guard let text = try? String(contentsOf: file.url, encoding: .utf8), text.hasPrefix("game ") else { return nil }
            return SourceDescription(title: "0100000000010000", kind: .base, version: 0, covers: [:], names: ["en": String(text.dropFirst(5))])
        }
    }
    func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool { false }
    func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]? { nil }
    func makesPipelines(_ artifact: ArtifactManifest) -> Bool { false }
    func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data { Data() }

    func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        throw EngineFailure(step: "unpack", logTail: [], reason: .buildFailed)
    }

    func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart {
        throw EngineFailure(step: "pipelines", logTail: [], reason: .buildFailed)
    }
}
