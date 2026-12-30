import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooBuildClient

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BurrowBuildClientTests {
    let fake = FakeBurrow(.fresh("Player"))
    let host: PersonID
    let client = BurrowBuildClient(roots: [:])

    init() async throws {
        try await fake.burrow.data.register(DataKinds.all)
        host = fake.requestFriendship(from: Profile(name: "Studio Mac"))
        try await fake.burrow.friends.accept(host)
    }

    var hostID: PersonRef { PersonRef(host) }

    func fromHost<Kind: PotooInterface.DataKind>(_ message: Kind) throws {
        try receive(message, from: host)
    }

    func receive<Kind: PotooInterface.DataKind>(_ message: Kind, from friend: PersonID) throws {
        fake.receive(.app(AppPayload(kind: KindName(Kind.descriptor.name), version: Kind.descriptor.version, bytes: try message.encoded())), from: friend)
    }

    func asked(_ request: BuildRequest) throws {
        fake.receive(.app(AppPayload(kind: KindName(BuildRequest.descriptor.name), version: BuildRequest.descriptor.version, bytes: try request.encoded())), from: fake.burrow.identity.me, in: .pair(host))
    }

    func catalog(published: Date = Date()) -> HostCatalog {
        HostCatalog(games: [HostGame(title: "0100000000010000", name: "Puzzle Game", base: "base", versions: [HostGame.Version(update: nil, number: 0, engines: ["nxnative": [.iPhone]])])], engines: [EngineOffer(traits: EngineTraits(engine: "nxnative", name: "Engine", targets: [EngineTarget(device: .iPhone, minimumOS: OSVersion(26))], buildsOn: [.macOS]), versions: [EngineVersion(name: "1.0", commit: "abc1234")], current: "abc1234")], published: published)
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

    @Test func aHostNoLongerAFriendIsNoLongerAHost() async throws {
        await client.connect(fake.burrow)
        try fromHost(catalog())
        let device = DeviceID(host.description)
        let peer = PeerDevice(person: host, device: try #require(device))
        try fake.setStatus(HostStatus(freeBytes: 1, queued: 0), in: StatusKind(HostStatus.self), from: peer)
        try await eventually {
            let catalog = await client.catalog(of: hostID)
            return await client.hosts().first?.status != nil && catalog != nil
        }
        await client.absorb(.friendRemoved(host))
        #expect(await client.hosts().isEmpty)
        #expect(await client.catalog(of: hostID) == nil)
    }

    @Test func aRequestToAHostWhoIsNoFriendWaitsForOneWhoKnowsThem() async throws {
        await client.connect(fake.burrow)
        let request = request(), stranger = PersonRef(fake.requestFriendship(from: Profile(name: "Other Mac")))
        let reason = await #expect(throws: Reason.self) { try await client.submit(request, to: stranger, attachments: []) }
        #expect(reason == .unknownHost)
        #expect(reason?.passes == true)
        #expect(await !client.hasAsked(request.id))
    }

    @Test func aHostRenamedOnThisDeviceIsListedUnderTheNewNameAtOnce() async throws {
        await client.connect(fake.burrow)
        try fromHost(catalog())
        try await eventually { await client.catalog(of: hostID) != nil }
        let changes = client.changes()
        try await fake.burrow.friends.setNickname("Den Mac", for: host)
        for await change in changes where change == .hosts {
            if await client.hosts().first?.name == "Den Mac" { break }
        }
        try await fake.burrow.friends.setNickname(nil, for: host)
        try await eventually { await client.hosts().first?.name == "Studio Mac" }
    }

    @Test func aHostThatMakesWayForAGameSaysSoToEachRequest() async throws {
        await client.connect(fake.burrow)
        let device = DeviceID(host.description)
        let peer = PeerDevice(person: host, device: try #require(device))
        let progress = { (id: BuildRequestID) in BuildProgress(job: "job", requests: [id], step: BuildStep(name: "compile", reused: false), stepIndex: 0, stepCount: 1, elapsed: .seconds(1)) }
        var status = HostStatus(freeBytes: 1, queued: 1, paused: .hostPlaying)
        try fake.setStatus(status, in: StatusKind(HostStatus.self), from: peer)
        try await eventually { await client.hosts().first?.status?.paused == .hostPlaying }
        let request = request()
        try await client.submit(request, to: hostID, attachments: [])
        try fromHost(BuildAccepted(request: request.id, job: "job"))
        var updates = client.updates(of: request, from: hostID).makeAsyncIterator()
        guard case .accepted = await updates.next() else { Issue.record("not accepted"); return }
        guard case .paused(.hostPlaying) = await updates.next() else { Issue.record("not paused"); return }

        status.paused = nil
        status.jobs = [progress(request.id)]
        try fake.setStatus(status, in: StatusKind(HostStatus.self), from: peer)
        guard case .paused(nil) = await updates.next() else { Issue.record("still paused"); return }
        guard case .standing(.running) = await updates.next() else { Issue.record("no progress"); return }
    }

    @Test func aRequestHearsItsPlaceInTheQueueAndThenItsProgress() async throws {
        await client.connect(fake.burrow)
        let device = DeviceID(host.description)
        let peer = PeerDevice(person: host, device: try #require(device))
        let request = request()
        var status = HostStatus(freeBytes: 1, queued: 3, queue: [QueuedBuild(requests: ["other"], ahead: 1), QueuedBuild(requests: [request.id], ahead: 2)])
        try fake.setStatus(status, in: StatusKind(HostStatus.self), from: peer)
        try await eventually { await client.hosts().first?.status?.queue?.count == 2 }
        try await client.submit(request, to: hostID, attachments: [])
        try fromHost(BuildAccepted(request: request.id, job: "job"))
        var updates = client.updates(of: request, from: hostID).makeAsyncIterator()
        guard case .accepted = await updates.next() else { Issue.record("not accepted"); return }
        #expect(await updates.next() == .standing(.queued(ahead: 2)))

        let progress = BuildProgress(job: "job", requests: [request.id], step: BuildStep(name: "compile", reused: false), stepIndex: 0, stepCount: 1, elapsed: .seconds(1))
        status.queue = []
        status.jobs = [progress]
        try fake.setStatus(status, in: StatusKind(HostStatus.self), from: peer)
        #expect(await updates.next() == .standing(.running(progress)))
        #expect(HostStatus(freeBytes: 1, queue: [QueuedBuild(requests: [request.id], ahead: 0)]).standing(of: request.id, after: .running(progress)) == .running(progress))
    }

    @Test func aRequestGoesToTheHostsConversationAndItsAnswersReplay() async throws {
        await client.connect(fake.burrow)
        let request = request()
        try await client.submit(request, to: hostID, attachments: [])
        let sent = try await fake.burrow.conversations.messages(of: Set(DataKinds.all.map { KindName($0.descriptor.name) }), in: .pair(host)).compactMap { message -> AppPayload? in
            guard case .app(let payload) = message.content else { return nil }
            return payload
        }
        #expect(sent.map(\.kind.rawValue) == [BuildRequest.descriptor.name])
        let first = try #require(sent.first)
        #expect(try BuildRequest.decoded(from: first.bytes, version: first.version).id == request.id)

        let accepted = BuildAccepted(request: request.id, job: "job")
        try fromHost(accepted)
        try fromHost(BuildFinished(request: request.id, result: .failed(step: "pack", logTail: ["no space"], reason: .notEnoughSpace)))
        var updates: [BuildUpdate] = []
        for await update in client.updates(of: request, from: hostID) { updates.append(update) }
        #expect(updates == [.accepted(accepted), .finished(.failed(step: "pack", logTail: ["no space"], reason: .notEnoughSpace))])
    }

    @Test func aClientStartedLaterReadsWhatTheHostAlreadySent() async throws {
        let request = request()
        try fromHost(catalog())
        try asked(request)
        try fromHost(BuildFinished(request: request.id, result: .failed(step: "pack", logTail: [], reason: .notEnoughSpace)))
        try fromHost(PipelineFailed(request: request.id, reason: .unsupported))
        await client.connect(fake.burrow)

        #expect(await client.hosts().map(\.id) == [hostID])
        var updates: [BuildUpdate] = []
        for await update in client.updates(of: request, from: hostID) { updates.append(update) }
        #expect(updates == [.finished(.failed(step: "pack", logTail: [], reason: .notEnoughSpace))])
        var pipelines = client.pipelineUpdates().makeAsyncIterator()
        #expect(await pipelines.next() == .failed(request: request.id, reason: .unsupported))
    }

    @Test func onlyTheHostThatWasAskedAnswersARequest() async throws {
        let stranger = fake.requestFriendship(from: Profile(name: "Someone Else"))
        try await fake.burrow.friends.accept(stranger)
        await client.connect(fake.burrow)
        let request = request()
        try await client.submit(request, to: hostID, attachments: [])
        try receive(BuildAccepted(request: request.id, job: "forged"), from: stranger)
        try receive(PipelineReady(request: request.id, chunk: Chunk(role: .pipelines, digest: "forged", size: 1)), from: stranger)
        try receive(BuildFinished(request: request.id, result: .failed(step: "forged", logTail: [], reason: .unsupported)), from: stranger)
        try receive(catalog(), from: stranger)
        try await eventually { await client.hosts().count == 1 }

        let accepted = BuildAccepted(request: request.id, job: "job")
        try fromHost(accepted)
        try fromHost(PipelineFailed(request: request.id, reason: .unsupported))
        try fromHost(BuildFinished(request: request.id, result: .failed(step: "pack", logTail: [], reason: .notEnoughSpace)))
        var updates: [BuildUpdate] = []
        for await update in client.updates(of: request, from: hostID) { updates.append(update) }
        #expect(updates == [.accepted(accepted), .finished(.failed(step: "pack", logTail: [], reason: .notEnoughSpace))])
        var pipelines = client.pipelineUpdates().makeAsyncIterator()
        #expect(await pipelines.next() == .failed(request: request.id, reason: .unsupported))
        try await client.cancel(request.id)
        #expect(try await sentKinds().last == BuildCancel.descriptor.name, "it is still the host's request")
    }

    @Test func anAnswerThatArrivesBeforeTheRequestFromAnotherDeviceStillCounts() async throws {
        await client.connect(fake.burrow)
        let request = request()
        let accepted = BuildAccepted(request: request.id, job: "job")
        try fromHost(accepted)
        try fromHost(catalog())
        try await eventually { await client.catalog(of: hostID) != nil }
        try asked(request)
        var updates = client.updates(of: request, from: hostID).makeAsyncIterator()
        #expect(await updates.next() == .accepted(accepted))
    }

    @Test func aRemovedHostLeavesNothingBehind() async throws {
        await client.connect(fake.burrow)
        let device = DeviceID(host.description)
        let peer = PeerDevice(person: host, device: try #require(device))
        try fromHost(catalog())
        try fake.setStatus(HostStatus(freeBytes: 1), in: StatusKind(HostStatus.self), from: peer)
        try await eventually {
            let catalog = await client.catalog(of: hostID)
            let status = await client.hosts().first?.status
            return catalog != nil && status != nil
        }
        await client.absorb(.friendRemoved(host))
        #expect(await client.hosts().isEmpty)
    }

    func sentKinds() async throws -> [String] {
        try await fake.burrow.conversations.messages(of: Set(DataKinds.all.map { KindName($0.descriptor.name) }), in: .pair(host)).compactMap { message -> String? in
            guard case .app(let payload) = message.content else { return nil }
            return payload.kind.rawValue
        }
    }

    @Test func aDisconnectedClientHearsNothingMoreAndCanConnectAgain() async throws {
        await client.connect(fake.burrow)
        await client.disconnect()
        try fromHost(catalog())
        #expect(await client.hosts().isEmpty)
        await client.connect(fake.burrow)
        #expect(await client.hosts().map(\.id) == [hostID])
    }

    @Test func aRequestMadeBeforeBurrowOpensGoesOutOnceItDoes() async throws {
        let request = request()
        let submitting = Task { try await client.submit(request, to: hostID, attachments: []) }
        try await eventually { await !client.awaitingConnection.isEmpty }
        #expect(try await sentKinds().isEmpty)
        await client.connect(fake.burrow)
        try await submitting.value
        #expect(try await sentKinds() == [BuildRequest.descriptor.name])
    }

    @Test func aCallWaitingForBurrowEndsWhenItsTaskIsCancelled() async throws {
        let submitting = Task { try await client.submit(request(), to: hostID, attachments: []) }
        try await eventually { await !client.awaitingConnection.isEmpty }
        submitting.cancel()
        await #expect(throws: Reason.cancelled) { try await submitting.value }
    }

    @Test func aTransferSaysWhatItWaitsForAndSinceWhenUntilItMovesAgain() async throws {
        let states: [FileProgress.State] = [.running(sources: 1), .waitingForSource, .waitingForSource, .waitingForDirectPath, .running(sources: 1), .done]
        let fetch = ScriptedFetch(states)
        let seen = Mutex<[TransferWait?]>([])
        let (last, _) = try await BurrowBuildClient.follow(fetch) { progress in seen.withLock { $0.append(progress.waiting) } }
        let waits = seen.withLock { $0 }
        #expect(waits.map { $0?.kind } == [nil, .source, .source, .directPath, nil, nil])
        #expect(waits[1]?.since == waits[2]?.since)
        #expect(last.waiting == nil && last.downloaded == 10)
    }

    @Test func aBigFileOffersTheRelayAtOnceWhenNoDirectPathCanCome() async throws {
        for isAtOnce in [true, false] {
            let offers = Mutex<[Bool]>([])
            _ = try await BurrowBuildClient.follow(ScriptedFetch([.waitingForSource, .waitingForDirectPath, .done]), offeringRelayAtOnce: isAtOnce) { progress in
                offers.withLock { $0.append(progress.offersRelay(at: Date())) }
            }
            #expect(offers.withLock { $0 } == [false, isAtOnce, false])
        }
    }

    @Test func whatTheHostAndTheAppSayIsInNoChat() async throws {
        await client.connect(fake.burrow)
        try fromHost(catalog())
        try await client.submit(request(), to: hostID, attachments: [])
        try await eventually { await client.catalog(of: hostID) != nil }
        #expect(await fake.burrow.conversations.open(.pair(host)).messages.isEmpty)
        #expect(fake.burrow.conversations.list.unreadTotal == 0)
        #expect(try await sentKinds() == [HostCatalog.descriptor.name, BuildRequest.descriptor.name])
    }

    @Test func anAnswerFromANewerHostEndsTheRequestAndSaysWhy() async throws {
        await client.connect(fake.burrow)
        let request = request()
        try await client.submit(request, to: hostID, attachments: [])
        let bytes = Data(#"{"request":"\#(request.id.rawValue)","result":{"unheard":{}}}"#.utf8)
        fake.receive(.app(AppPayload(kind: KindName(BuildFinished.descriptor.name), version: BuildFinished.descriptor.version + 1, bytes: bytes)), from: host)
        var last: BuildUpdate?
        for await update in client.updates(of: request, from: hostID) { last = update }
        #expect(last == .finished(.failed(step: "receive", logTail: [], reason: .needsNewerApp)))
    }

    @Test func anOlderCatalogDoesNotReplaceANewerOne() async throws {
        await client.connect(fake.burrow)
        let newer = catalog(published: Date(timeIntervalSince1970: 2000))
        var older = catalog(published: Date(timeIntervalSince1970: 1000))
        older.engines[0].current = "old"
        try fromHost(newer)
        try await eventually { await client.catalog(of: hostID) != nil }
        let next = request()
        try await client.submit(next, to: hostID, attachments: [])
        try fromHost(older)
        try fromHost(BuildFinished(request: next.id, result: .failed(step: "pack", logTail: [], reason: .notEnoughSpace)))
        for await _ in client.updates(of: next, from: hostID) {}
        #expect(await client.catalog(of: hostID)?.engines.map(\.current) == ["abc1234"])
    }
}

final class ScriptedFetch: FileFetch {
    let file = FileRef(of: Data(count: 10))
    let progress: AsyncStream<FileProgress>

    init(_ states: [FileProgress.State]) {
        let (progress, updates) = AsyncStream<FileProgress>.makeStream()
        for (index, state) in states.enumerated() {
            updates.yield(FileProgress(total: 10, reusedLocally: 0, downloaded: index == states.count - 1 ? 10 : UInt64(index), state: state))
        }
        updates.finish()
        self.progress = progress
    }

    func pause() async {}
    func resume() async {}
    func cancel() async {}
    func allowRelay() async {}
    func feed(from location: FileLocation) async {}
}
