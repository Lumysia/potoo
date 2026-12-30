import Foundation
import GRDB
import PotooFakes
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooTestSupport
import Synchronization
import Testing

struct Rig {
    static let person: PersonRef = "player"
    static let game = FakeSamples.lanternValley

    let world: FakeWorld
    let host: FakeBuildHost
    let client: Switchboard
    let storage: FakeStorage
    let engine: FakeEngineRuntime
    let engines: EngineRegistry
    let device: DeviceInfo
    let libraryDatabase: DatabaseQueue
    let installDatabase: DatabaseQueue
    let library: Library
    let installer: GameInstaller
    let clock: TestClock
    let opened = Opened()

    static func make(engineMods: Set<Capability> = [.resourceMods, .codeMods, .codePlugins], takesDownloadedCode: Bool = true, availableBytes: Int64 = 100_000_000_000, world: FakeWorld = FakeWorld(), otherHosts: [FakeBuildHost] = [], thisMacChunks: (any ThisMacChunks)? = nil, announceCableWants: (@Sendable () -> Void)? = nil) async throws -> Rig {
        let host = FakeBuildHost(id: "build-host", name: "Studio", world: world, catalog: FakeSamples.catalog())
        try await host.publish(to: [person])
        for other in otherHosts { try await other.publish(to: [person]) }
        let device = DeviceInfo(id: "player-phone", deviceClass: .iPhone, os: OSVersion(26, 2), gpuArchitecture: "apple9")
        let engine = FakeEngineRuntime(device: device.id)
        let engines = try EngineRegistry([EngineDescriptor(id: engine.engine, name: "Fake engine", runtime: engine, mods: engineMods)])
        let client = Switchboard(FakeBuildServiceClient(world: world, person: person, hosts: [host] + otherHosts))
        let libraryDatabase = try DatabaseQueue()
        let library = try Library(games: try HomeMenu(libraryDatabase), player: try DatabaseQueue())
        try await library.add(game, from: host.id)
        try await library.choose(choice())
        let storage = FakeStorage(availableBytes: availableBytes)
        let installDatabase = try DatabaseQueue()
        let clock = TestClock()
        let rig = Rig(
            world: world, host: host, client: client, storage: storage, engine: engine, engines: engines, device: device,
            libraryDatabase: libraryDatabase, installDatabase: installDatabase, library: library,
            installer: try makeInstaller(database: installDatabase, device: device, library: library, client: client, engines: engines, takesDownloadedCode: takesDownloadedCode, storage: storage, clock: clock, thisMacChunks: thisMacChunks, announceCableWants: announceCableWants),
            clock: clock
        )
        await rig.installer.start()
        return rig
    }

    static func makeInstaller(database: DatabaseQueue, device: DeviceInfo, library: Library, client: any BuildServiceClient, engines: EngineRegistry, takesDownloadedCode: Bool = true, storage: FakeStorage, clock: TestClock, volumes: URL = FolderPresence.volumes, thisMacChunks: (any ThisMacChunks)? = nil, announceCableWants: (@Sendable () -> Void)? = nil) throws -> GameInstaller {
        try GameInstaller(database: database, device: device, library: library, client: client, engines: engines, takesDownloadedCode: takesDownloadedCode, storage: storage, workshopKinds: try Registry(WorkshopKind.standard), thisMacChunks: thisMacChunks, volumes: volumes, now: { clock.now }, announceCableWants: announceCableWants)
    }

    func reopened(client: (any BuildServiceClient)? = nil, volumes: URL = FolderPresence.volumes, thisMacChunks: (any ThisMacChunks)? = nil) async throws -> GameInstaller {
        await finish()
        let installer = try Rig.makeInstaller(database: installDatabase, device: device, library: library, client: client ?? FakeBuildServiceClient(world: world, person: Rig.person, hosts: [host]), engines: engines, storage: storage, clock: clock, volumes: volumes, thisMacChunks: thisMacChunks)
        opened.add(installer)
        await installer.start()
        return installer
    }

    static func choice(update: Digest? = nil, dlc: [Digest] = []) -> PlayChoice {
        PlayChoice(title: game.title, host: "build-host", base: game.base, update: update, dlc: dlc, chosen: Date(timeIntervalSince1970: 1_000))
    }

    var title: TitleID { Rig.game.title }

    func finish() async {
        await installer.stop()
        for installer in opened.all {
            await installer.stop()
        }
    }

    func state() async -> InstallState {
        await installer.state(of: title)
    }

    @discardableResult
    func install(on installer: GameInstaller? = nil) async throws -> InstalledBuild {
        let installer = installer ?? self.installer
        let before = await installer.state(of: title).current?.request
        try await installer.prepare(title, on: nil)
        try await eventually {
            let state = await installer.state(of: title)
            return state.preparation == nil && state.current != nil && state.current?.request != before
        }
        return try #require(await installer.state(of: title).current)
    }

    func decided(after change: () async throws -> Void) async throws {
        var decisions = installer.changes().makeAsyncIterator()
        try await change()
        while let title = await decisions.next(), title != self.title {}
    }

    @discardableResult
    func choose(_ choice: PlayChoice) async throws -> InstalledBuild {
        let before = await state().current?.request
        try await library.choose(choice)
        try await installer.prepare(title, on: nil)
        try await eventually {
            let state = await state()
            return state.preparation == nil && state.current?.request != before
        }
        return try #require(await state().current)
    }

    func settled(after request: BuildRequestID) async -> Bool {
        let state = await state()
        return state.preparation == nil && state.current != nil && state.current?.request != request
    }

    func chunkFiles() -> Set<String> {
        let folder = storage.folder(.installs).appending(path: "chunks")
        return Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }
}

final class Opened: Sendable {
    private let installers = Mutex<[GameInstaller]>([])

    func add(_ installer: GameInstaller) {
        installers.withLock { $0.append(installer) }
    }

    var all: [GameInstaller] {
        installers.withLock { $0 }
    }
}

actor Gate {
    enum Call: Hashable, Sendable {
        case cancel
        case fetch
        case pipeline
        case updates
    }

    private var counts: [Call: Int] = [:]
    private var traps: [Call: Int] = [:]
    private var held: [Call: CheckedContinuation<Void, Never>] = [:]

    func trap(_ call: Call, after: Int = 0) {
        traps[call] = counts[call, default: 0] + after + 1
    }

    func isHolding(_ call: Call) -> Bool {
        held[call] != nil
    }

    func release(_ call: Call) {
        traps[call] = nil
        held.removeValue(forKey: call)?.resume()
    }

    func pass(_ call: Call) async {
        counts[call, default: 0] += 1
        guard traps[call] == counts[call] else { return }
        await withCheckedContinuation { held[call] = $0 }
    }
}

final class TestClock: Sendable {
    private let offset = Mutex<TimeInterval>(0)

    var now: Date { Date().addingTimeInterval(offset.withLock { $0 }) }

    func advance(days: Double) {
        offset.withLock { $0 += days * 86_400 }
    }
}

actor Switchboard: BuildServiceClient {
    private let base: FakeBuildServiceClient
    let gate = Gate()
    private(set) var isOffline = false
    private(set) var hidesCatalogs = false
    private(set) var fetchDelay: Duration = .zero
    private(set) var fetched: [Digest] = []
    private(set) var refusedFetches = 0
    private(set) var verified: [URL] = []
    private(set) var held: [Digest: URL] = [:]

    init(_ base: FakeBuildServiceClient) {
        self.base = base
    }

    func reachHostsOnlyByRelay(_ only: Bool) async {
        await base.reachHostsOnlyByRelay(only)
    }

    func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    func setFetchDelay(_ delay: Duration) {
        fetchDelay = delay
    }

    func hosts() async -> [BuildHost] { await base.hosts() }
    func hideCatalogs(_ hidden: Bool) {
        hidesCatalogs = hidden
    }

    func catalog(of host: PersonRef) async -> HostCatalog? { hidesCatalogs ? nil : await base.catalog(of: host) }

    func submit(_ request: BuildRequest, to host: PersonRef, attachments: [URL]) async throws(Reason) {
        guard !isOffline else { throw .offline }
        try await base.submit(request, to: host, attachments: attachments)
    }

    func cancel(_ request: BuildRequestID) async throws(Reason) {
        await gate.pass(.cancel)
        try await base.cancel(request)
    }

    func allowRelay(for request: BuildRequestID) async {
        await base.allowRelay(for: request)
    }

    func fetchCover(_ cover: CoverImage, from host: PersonRef, to destination: URL) async throws(Reason) {
        try await base.fetchCover(cover, from: host, to: destination)
    }

    nonisolated func pipelineUpdates() -> AsyncStream<PipelineUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: PipelineUpdate.self)
        let task = Task {
            for await update in base.pipelineUpdates() {
                await gate.pass(.pipeline)
                continuation.yield(update)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    nonisolated func updates(of request: BuildRequest, from host: PersonRef) -> AsyncStream<BuildUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: BuildUpdate.self)
        let task = Task {
            await gate.pass(.updates)
            for await update in base.updates(of: request, from: host) {
                continuation.yield(update)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func fetch(_ chunk: Chunk, of request: BuildRequestID, to destination: URL, progress: @escaping @Sendable (TransferProgress) -> Void) async throws(Reason) {
        guard !isOffline else {
            refusedFetches += 1
            throw .offline
        }
        fetched.append(chunk.digest)
        await gate.pass(.fetch)
        try? await Task.sleep(for: fetchDelay)
        guard !Task.isCancelled else { throw .cancelled }
        try await base.fetch(chunk, of: request, to: destination, progress: progress)
    }

    func verify(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async throws(Reason) -> Bool {
        verified.append(file)
        return try await base.verify(chunk, of: request, at: file)
    }

    func hold(_ chunk: Chunk, of request: BuildRequestID, at file: URL) async {
        held[chunk.digest] = file
    }

    func letGo(_ chunks: Set<Digest>) async {
        for chunk in chunks { held[chunk] = nil }
    }

    func reportHeld(_ chunks: HeldChunks, to host: PersonRef) async throws(Reason) {
        guard !isOffline else { throw .offline }
        try await base.reportHeld(chunks, to: host)
    }

    func removeBuildFolder(_ host: PersonRef) async throws(Reason) { try await base.removeBuildFolder(host) }
    nonisolated func changes() -> AsyncStream<BuildClientChange> { base.changes() }
}
