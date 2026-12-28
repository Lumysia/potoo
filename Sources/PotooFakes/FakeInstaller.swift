import Foundation
import PotooInterface

public actor FakeInstaller: Installer {
    private let world: FakeWorld
    private let person: PersonRef
    private let device: DeviceInfo
    private let library: any GameLibrary
    private let client: any BuildServiceClient
    private let engines: EngineRegistry
    private let storage: any AppStorage
    private let kinds: Registry<WorkshopKind>
    private let workshop: (any Workshop)?
    private var installs: [TitleID: InstallState] = [:]
    private var history: [TitleID: [InstallState.Preparation]] = [:]
    private var running: [TitleID: Task<Void, Never>] = [:]
    private var active: [TitleID: (request: BuildRequestID, host: PersonRef)] = [:]
    private var owners: [TitleID: UUID] = [:]
    private var archives: [BuildRequestID: Chunk] = [:]
    private var prepared: [TitleID: PlayChoice] = [:]
    private var madeFrom: [BuildRequestID: PlayChoice] = [:]
    private var contents: [BuildRequestID: BuildContents] = [:]
    private let hub = EventHub<TitleID>()
    private let moves = EventHub<InstallProgress>()

    public init(world: FakeWorld, person: PersonRef, device: DeviceInfo, library: any GameLibrary, client: any BuildServiceClient, engines: EngineRegistry, storage: any AppStorage, kinds: Registry<WorkshopKind>, workshop: (any Workshop)? = nil) {
        self.world = world
        self.person = person
        self.device = device
        self.library = library
        self.client = client
        self.engines = engines
        self.storage = storage
        self.kinds = kinds
        self.workshop = workshop
    }

    public func follow() {
        let changes = library.changes()
        Task { [weak self] in
            for await change in changes {
                guard let self else { return }
                guard case .choice(let title) = change else { continue }
                await self.changed(title)
                guard await wants(title), await isNewChoice(title), await rebuildsOnChoice(title) else { continue }
                await startPipeline(title)
            }
        }
        let pipelines = client.pipelineUpdates()
        Task { [weak self] in
            for await update in pipelines {
                guard let self else { return }
                if case .ready(let request, let chunk) = update { await addPipelines(chunk, of: request) }
            }
        }
    }

    public func state(of title: TitleID) async -> InstallState {
        var state = installs[title] ?? InstallState(title: title)
        if let current = state.current {
            state.blocked = await (try? engines.runtime(for: current))?.launchBlocker(of: current, on: device)
            if state.preparation?.isWorking != true, let choice = await library.choice(for: title), let catalog = await client.catalog(of: choice.host) {
                state.update = catalog.update(of: current.artifact, madeFrom: madeFrom[current.request], choice: choice, on: device, with: engines, codeMods: codeMods(of:for:))
            }
        }
        return state
    }

    public func states() async -> [InstallState] {
        var states: [InstallState] = []
        for title in installs.keys.sorted() {
            states.append(await state(of: title))
        }
        return states
    }

    public func preparations(of title: TitleID) -> [InstallState.Preparation] {
        history[title] ?? []
    }

    public func forgetContents(of title: TitleID) {
        installs[title]?.current?.contents = nil
    }

    public func waitUntilIdle(_ title: TitleID) async {
        _ = await running[title]?.valueUnlessCancelled()
    }

    public func prepare(_ title: TitleID, on target: DeviceRef?) async throws(Reason) {
        let target = target ?? device.id
        try await world.write(InstallIntent(device: target, title: title, wanted: true, at: Date()), for: person)
        if target == device.id {
            startPipeline(title)
        }
    }

    public func allowRelay(_ title: TitleID) async {
        guard let request = active[title]?.request else { return }
        await client.allowRelay(for: request)
    }

    public func cancel(_ title: TitleID) async {
        owners[title] = nil
        running[title]?.cancel()
        if let active = active.removeValue(forKey: title) {
            try? await client.cancel(active.request)
        }
        set(title, nil)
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
            if !(try await client.verify(chunk, of: current.request, at: url)) {
                try await client.fetch(chunk, of: current.request, to: url) { _ in }
            }
        }
    }

    public func rollBack(_ title: TitleID) async throws(Reason) {
        let fallback = try swapToFallback(title)
        if var made = madeFrom[fallback.request] {
            made.chosen = Date()
            try await library.choose(made)
        }
    }

    @discardableResult
    private func swapToFallback(_ title: TitleID) throws(Reason) -> InstalledBuild {
        guard var state = installs[title], let fallback = state.fallback else { throw .noFallback }
        state.current = fallback
        state.fallback = nil
        state.awaitingFirstLaunch = false
        installs[title] = state
        hub.send(title)
        return fallback
    }

    public func firstLaunchEnded(_ title: TitleID, request: BuildRequestID, playable: Bool) async {
        guard var state = installs[title], state.current?.request == request, state.awaitingFirstLaunch else { return }
        if playable {
            state.fallback = nil
            state.awaitingFirstLaunch = false
            installs[title] = state
            hub.send(title)
        } else if state.fallback != nil {
            _ = try? swapToFallback(title)
        } else {
            state.preparation = .failed(.firstLaunchFailed)
            installs[title] = state
            hub.send(title)
        }
    }

    public func reclaimable() async -> [Reclaimable] {
        var items: [Reclaimable] = []
        for state in installs.values {
            if let fallback = state.fallback {
                let kept = Set((state.current?.artifact.chunks(for: device) ?? []).map(\.digest))
                let bytes = fallback.artifact.chunks(for: device).filter { !kept.contains($0.digest) }.reduce(0) { $0 + $1.size }
                items.append(Reclaimable(title: state.title, kind: .fallback, bytes: bytes, builds: [fallback.request]))
            }
            let builds = [state.current, state.fallback].compactMap { $0 }
            if !builds.isEmpty {
                var seen = Set<Digest>()
                let bytes = builds.flatMap { $0.artifact.chunks(for: device) }.filter { seen.insert($0.digest).inserted }.reduce(0) { $0 + $1.size }
                items.append(Reclaimable(title: state.title, kind: .installed, bytes: bytes, builds: Set(builds.map(\.request))))
            }
        }
        for state in installs.values {
            guard let current = state.current, let runtime = try? engines.runtime(for: current) else { continue }
            let bytes = await runtime.cacheBytes(of: state.title)
            if bytes > 0 { items.append(Reclaimable(title: state.title, kind: .cache, bytes: bytes, builds: [])) }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    public func reclaim(_ item: Reclaimable) async throws(Reason) {
        guard var state = installs[item.title] else { throw .notFound }
        switch item.kind {
        case .fallback:
            guard let fallback = state.fallback else { throw .noFallback }
            guard item.builds == [fallback.request] else { throw .notFound }
            remove(fallback, keeping: state.current)
            state.fallback = nil
        case .installed:
            let builds = [state.current, state.fallback].compactMap { $0 }
            guard !builds.isEmpty else { throw .notInstalled }
            guard item.builds == Set(builds.map(\.request)) else { throw .notFound }
            for build in builds { remove(build, keeping: nil) }
            state.current = nil
            state.fallback = nil
        case .cache:
            guard let current = state.current else { throw .notInstalled }
            try await engines.runtime(for: current).clearCache(of: item.title)
        }
        installs[item.title] = state
        hub.send(item.title)
    }

    private func remove(_ build: InstalledBuild, keeping other: InstalledBuild?) {
        let kept = Set(other?.files.values.map(\.path) ?? [])
        for url in build.files.values where !kept.contains(url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: build.folder)
    }

    public func launchAvailability(of title: TitleID) async -> Availability {
        await state(of: title).launch
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }

    public nonisolated func progress() -> AsyncStream<InstallProgress> {
        moves.subscribe()
    }

    private func isNewChoice(_ title: TitleID) async -> Bool {
        await library.choice(for: title) != prepared[title]
    }

    private func changed(_ title: TitleID) {
        hub.send(title)
    }

    private func rebuildsOnChoice(_ title: TitleID) -> Bool {
        installs[title]?.current == nil || installs[title]?.preparation?.isWorking == true
    }

    private func codeMods(of choice: PlayChoice, for engine: EngineID) -> [ModSelection] {
        choice.mods.filter { mod in
            guard let kind = kinds[mod.kind], let engine = engines[engine] else { return false }
            return kind.effect[device.deviceClass.platform].goesIntoBuild && engine.uses(kind)
        }
    }

    private func wants(_ title: TitleID) async -> Bool {
        await world.records(InstallIntent.self, of: person).contains { $0.device == device.id && $0.title == title && $0.wanted }
    }

    private func addPipelines(_ chunk: Chunk, of request: BuildRequestID) async {
        guard chunk.variant == device.gpuArchitecture else { return }
        archives[request] = chunk
        guard let title = installs.first(where: { $0.value.current?.request == request })?.key else { return }
        let url = storage.folder(.installs).appendingPathComponent(chunk.digest.rawValue)
        guard installs[title]?.current?.files[chunk.digest] == nil, (try? await client.fetch(chunk, of: request, to: url) { _ in }) != nil else { return }
        guard installs[title]?.current?.request == request else { return }
        installs[title]?.current?.files[chunk.digest] = url
        hub.send(title)
    }

    private func startPipeline(_ title: TitleID) {
        running[title]?.cancel()
        let owner = UUID()
        owners[title] = owner
        running[title] = Task { await self.prepareBuild(title, owner: owner) }
    }

    private func prepareBuild(_ title: TitleID, owner: UUID) async {
        do throws(Reason) {
            let request = try await makeRequest(title)
            try claim(title, owner)
            active[title] = (request.request.id, request.host)
            set(title, .building(nil))
            var standing: BuildStanding?
            var paused: Reason?
            try await client.submit(request.request, to: request.host, attachments: request.attachments)
            for await update in client.updates(of: request.request, from: request.host) {
                try claim(title, owner)
                switch update {
                case .accepted: break
                case .standing(let now):
                    standing = now
                    set(title, .building(standing, paused: paused))
                case .paused(let reason):
                    paused = reason
                    set(title, .building(standing, paused: paused))
                case .finished(.failed(let step, _, let reason)):
                    set(title, .failed(reason.with(["step": step])))
                    return
                case .finished(.built(let artifact)):
                    try await install(artifact, request: request.request.id, host: request.host, owner: owner)
                }
            }
        } catch {
            if owners[title] == owner { set(title, .failed(error)) }
        }
    }

    private func claim(_ title: TitleID, _ owner: UUID) throws(Reason) {
        guard owners[title] == owner else { throw .cancelled }
    }

    private func makeRequest(_ title: TitleID) async throws(Reason) -> (request: BuildRequest, host: PersonRef, attachments: [URL]) {
        guard let choice = await library.choice(for: title) else { throw .noPlayChoice }
        prepared[title] = choice
        guard let catalog = await client.catalog(of: choice.host) else { throw .unknownHost }
        let build = try catalog.engine(for: choice, on: device, with: engines)
        let codeMods = codeMods(of: choice, for: build.engine)
        var attachments: [URL] = []
        for mod in codeMods {
            guard let workshop else { throw .modNotDownloaded }
            attachments += try await workshop.files(of: mod)
        }
        guard let target = try catalog.engines.first(where: { $0.id == build.engine })?.traits.target(for: device) else { throw .noEngineForDevice }
        let manifest = BuildManifest(
            title: title, engine: build.engine, engineCommit: build.commit, target: target,
            base: choice.base, update: choice.update, dlc: choice.dlc, codeMods: codeMods.flatMap(\.files)
        )
        let held = installs[title]?.current.map { Array($0.files.keys) } ?? []
        let request = BuildRequest(manifest: manifest, device: device, heldChunks: held)
        madeFrom[request.id] = choice
        contents[request.id] = BuildContents(of: choice, in: catalog.games.first { $0.title == title })
        return (request, choice.host, attachments)
    }

    private func install(_ artifact: ArtifactManifest, request: BuildRequestID, host: PersonRef, owner: UUID) async throws(Reason) {
        let title = artifact.title
        let needed = artifact.chunks(for: device)
        let folder = storage.folder(.installs)
        let missing = needed.filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.digest.rawValue).path) }
        let total = missing.reduce(Int64(0)) { $0 + $1.size }
        let available = try await storage.availableBytes(in: .installs)
        try claim(title, owner)
        guard total <= available else {
            throw Reason.notEnoughSpace.with(["needed": String(total), "available": String(available)])
        }
        set(title, .downloadable)
        let reused = needed.filter { !missing.contains($0) }.reduce(Int64(0)) { $0 + $1.size }
        var done: Int64 = 0
        var files: [Digest: URL] = [:]
        for chunk in needed {
            let url = folder.appendingPathComponent(chunk.digest.rawValue)
            files[chunk.digest] = url
            guard missing.contains(chunk) else { continue }
            set(title, .downloading(TransferProgress(reused: reused, downloaded: done, toDownload: total)))
            try await client.fetch(chunk, of: request, to: url) { _ in }
            try claim(title, owner)
            done += chunk.size
        }
        set(title, .downloading(TransferProgress(reused: reused, downloaded: done, toDownload: total)))
        set(title, .placing)
        let build = InstalledBuild(request: request, artifact: artifact, files: files, folder: folder.appendingPathComponent("builds/\(artifact.buildKey.rawValue)"), contents: contents[request])
        try await engines.runtime(for: build).place(build)
        try claim(title, owner)
        owners[title] = nil
        var state = installs[title] ?? InstallState(title: title)
        if let current = state.current, !state.awaitingFirstLaunch {
            state.fallback = current
        }
        state.current = build
        state.awaitingFirstLaunch = true
        state.preparation = nil
        installs[title] = state
        active[title] = nil
        hub.send(title)
        if let archive = archives[request] { await addPipelines(archive, of: request) }
        try await client.reportHeld(HeldChunks(device: device.id, chunks: installs.values.flatMap { $0.current.map { Array($0.files.keys) } ?? [] }.sorted()), to: host)
    }

    private func set(_ title: TitleID, _ preparation: InstallState.Preparation?) {
        var state = installs[title] ?? InstallState(title: title)
        let last = state.preparation
        state.preparation = preparation
        installs[title] = state
        if let preparation {
            history[title, default: []].append(preparation)
            moves.send(InstallProgress(title: title, preparation: preparation))
            if last?.isSameStep(as: preparation) == true { return }
        }
        hub.send(title)
    }
}
