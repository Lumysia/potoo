import Foundation
import PotooInterface

/// Installs on one device: turns the library's play choice into a fixed request, follows the
/// build, fetches only missing chunks, switches atomically and keeps the previous build until
/// the new one has played once. Every phase it passes through is kept for tests to read.
public actor FakeInstaller: Installer {
    private let world: FakeWorld
    private let person: PersonID
    private let device: DeviceInfo
    private let library: any GameLibrary
    private let client: any BuildServiceClient
    private let storage: any AppStorage
    private let kinds: Registry<WorkshopKind>
    private let workshop: (any Workshop)?
    private let minimumOS: OSVersion
    private var installs: [TitleID: InstallState] = [:]
    private var history: [TitleID: [InstallState.Phase]] = [:]
    private var running: [TitleID: Task<Void, Never>] = [:]
    private var active: [TitleID: (request: BuildRequestID, host: PersonID)] = [:]
    private var prepared: [TitleID: PlayChoice] = [:]
    private let hub = EventHub<TitleID>()

    public init(world: FakeWorld, person: PersonID, device: DeviceInfo, library: any GameLibrary, client: any BuildServiceClient, storage: any AppStorage, kinds: Registry<WorkshopKind>, workshop: (any Workshop)? = nil, minimumOS: OSVersion = OSVersion(26)) {
        self.world = world
        self.person = person
        self.device = device
        self.library = library
        self.client = client
        self.storage = storage
        self.kinds = kinds
        self.workshop = workshop
        self.minimumOS = minimumOS
    }

    /// Prepares a new build whenever the play choice of a game this device wants changes.
    public func follow() {
        let changes = library.changes()
        Task { [weak self] in
            for await change in changes {
                guard let self else { return }
                guard case .choice(let title) = change, await wants(title), await isNewChoice(title) else { continue }
                await startPipeline(title)
            }
        }
    }

    public func state(of title: TitleID) async -> InstallState {
        installs[title] ?? InstallState(title: title)
    }

    public func states() async -> [InstallState] {
        installs.values.sorted { $0.title < $1.title }
    }

    /// Every phase a game passed through, in order.
    public func phases(of title: TitleID) -> [InstallState.Phase] {
        history[title] ?? []
    }

    /// Waits for the game's current preparation to finish.
    public func waitUntilIdle(_ title: TitleID) async {
        await running[title]?.value
    }

    public func prepare(_ title: TitleID, on target: DeviceID?) async throws(Reason) {
        let target = target ?? device.id
        try await world.write(InstallIntent(device: target, title: title, wanted: true, at: Date()), for: person)
        if target == device.id {
            startPipeline(title)
        }
    }

    public func cancel(_ title: TitleID) async {
        running[title]?.cancel()
        if let active = active.removeValue(forKey: title) {
            try? await client.cancel(active.request)
        }
        let current = installs[title]?.current
        set(title, current == nil ? .notPrepared : .playable)
    }

    public func delete(_ title: TitleID) async throws(Reason) {
        await cancel(title)
        try await world.write(InstallIntent(device: device.id, title: title, wanted: false, at: Date()), for: person)
        for url in [installs[title]?.current, installs[title]?.fallback].compactMap({ $0 }).flatMap({ $0.files.values }) {
            try? FileManager.default.removeItem(at: url)
        }
        installs[title] = nil
        hub.send(title)
    }

    public func verify(_ title: TitleID) async throws(Reason) {
        guard let current = installs[title]?.current else { throw .notFound }
        for chunk in current.artifact.chunks(for: device) {
            guard let url = current.files[chunk.digest] else { continue }
            let intact = FileManager.default.contents(atPath: url.path).map { FakeDigest.of($0) == chunk.digest } ?? false
            if !intact {
                try await client.fetch(chunk, of: current.request, to: url) { _ in }
            }
        }
    }

    public func rollBack(_ title: TitleID) async throws(Reason) {
        guard var state = installs[title], let fallback = state.fallback else { throw Reason("no-fallback") }
        state.current = fallback
        state.fallback = nil
        installs[title] = state
        set(title, .playable)
    }

    public func firstLaunchEnded(_ title: TitleID, request: BuildRequestID, playable: Bool) async {
        guard var state = installs[title], state.current?.request == request, state.phase == .installedAwaitingFirstLaunch else { return }
        if playable {
            state.fallback = nil
            installs[title] = state
            set(title, .playable)
        } else if state.fallback != nil {
            try? await rollBack(title)
        } else {
            set(title, .failed(Reason("first-launch-failed")))
        }
    }

    public func launchAvailability(of title: TitleID) async -> Availability {
        guard let state = installs[title], state.current != nil else { return .unavailable(Reason("not-installed")) }
        if case .failed(let reason) = state.phase { return .unavailable(reason) }
        return .available
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }

    private func isNewChoice(_ title: TitleID) async -> Bool {
        await library.choice(for: title) != prepared[title]
    }

    private func wants(_ title: TitleID) async -> Bool {
        await world.records(InstallIntent.self, of: person).contains { $0.device == device.id && $0.title == title && $0.wanted }
    }

    private func startPipeline(_ title: TitleID) {
        running[title]?.cancel()
        running[title] = Task { await self.prepareBuild(title) }
    }

    private func prepareBuild(_ title: TitleID) async {
        do throws(Reason) {
            let request = try await makeRequest(title)
            active[title] = (request.request.id, request.host)
            set(title, .building(nil))
            try await client.submit(request.request, to: request.host, attachments: request.attachments)
            for await update in client.updates(of: request.request.id) {
                guard active[title]?.request == request.request.id else { return }
                switch update {
                case .accepted: set(title, .building(nil))
                case .progress(let progress): set(title, .building(progress))
                case .chunkReady: break
                case .finished(.failed(let step, _, let reason)):
                    var failure = reason
                    failure.details["step"] = step
                    set(title, .failed(failure))
                    return
                case .finished(.built(let artifact)):
                    try await install(artifact, request: request.request.id, host: request.host)
                }
            }
        } catch {
            set(title, .failed(error))
        }
    }

    private func makeRequest(_ title: TitleID) async throws(Reason) -> (request: BuildRequest, host: PersonID, attachments: [URL]) {
        guard let choice = await library.choice(for: title) else { throw Reason("no-play-choice") }
        prepared[title] = choice
        guard let catalog = await client.catalog(of: choice.host) else { throw Reason("host-unknown") }
        let codeMods = choice.mods.filter { kinds[$0.kind]?.effect[device.deviceClass.platform] == .build }
        var attachments: [URL] = []
        for mod in codeMods {
            guard let workshop else { throw Reason("mod-files-missing") }
            attachments += try await workshop.files(of: mod)
        }
        let manifest = BuildManifest(
            title: title, engine: catalog.engine, engineCommit: catalog.engineCommit,
            target: BuildTarget(platform: device.deviceClass.platform, minimumOS: minimumOS),
            base: choice.base, update: choice.update, dlc: choice.dlc, codeMods: codeMods.flatMap(\.files)
        )
        let held = installs[title]?.current.map { Array($0.files.keys) } ?? []
        return (BuildRequest(manifest: manifest, device: device, heldChunks: held), choice.host, attachments)
    }

    private func install(_ artifact: ArtifactManifest, request: BuildRequestID, host: PersonID) async throws(Reason) {
        let title = artifact.title
        let needed = artifact.chunks(for: device)
        let folder = storage.folder(.installs)
        let missing = needed.filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.digest.rawValue).path) }
        let total = missing.reduce(Int64(0)) { $0 + $1.size }
        guard total <= (try await storage.availableBytes()) else {
            throw Reason.notEnoughSpace
        }
        set(title, .downloadable)
        var done: Int64 = 0
        var files: [Digest: URL] = [:]
        for chunk in needed {
            let url = folder.appendingPathComponent(chunk.digest.rawValue)
            files[chunk.digest] = url
            guard missing.contains(chunk) else { continue }
            set(title, .downloading(WorkProgress(done: done, total: total)))
            try await client.fetch(chunk, of: request, to: url) { _ in }
            done += chunk.size
        }
        set(title, .downloading(WorkProgress(done: done, total: total)))
        set(title, .awaitingSignature)
        var state = installs[title] ?? InstallState(title: title)
        state.fallback = state.current ?? state.fallback
        state.current = InstalledBuild(request: request, artifact: artifact, files: files)
        installs[title] = state
        active[title] = nil
        set(title, .installedAwaitingFirstLaunch)
        try await client.reportHeld(HeldChunks(device: device.id, chunks: installs.values.flatMap { $0.current.map { Array($0.files.keys) } ?? [] }.sorted()), to: host)
    }

    private func set(_ title: TitleID, _ phase: InstallState.Phase) {
        var state = installs[title] ?? InstallState(title: title)
        state.phase = phase
        installs[title] = state
        history[title, default: []].append(phase)
        hub.send(title)
    }
}
