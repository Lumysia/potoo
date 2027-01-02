import Foundation
import GRDB
import PotooInterface

public struct EngineSetup: Sendable {
    public var builder: any EngineBuilder
    public var versions: [EngineVersion]
    public var setting: EngineSwitch
    public var missing: Reason?

    public init(builder: any EngineBuilder, versions: [EngineVersion], setting: EngineSwitch = .newest, missing: Reason? = nil) {
        self.builder = builder
        self.versions = versions
        self.setting = setting
        self.missing = missing
    }

    public mutating func add(_ commit: String, upstream: String?, isUpstream: Bool) throws(Reason) -> EngineVersion {
        try versions.add(commit, upstream: upstream, isUpstream: isUpstream || builder.isUnmodified)
    }
}

struct HostedEngine {
    var setup: EngineSetup
    var ready: Set<String> = []
    var current: String?
    var problem: Reason?
    var compilers: [String: Result<Compiler, Reason>] = [:]
    var fetching: Fetching?

    /// The version being got now and how far it is.
    struct Fetching {
        let commit: String
        private(set) var arrived: Int64 = 0
        private(set) var total: Int64?
        private(set) var bytesPerSecond: Int64?
        private var rate = TransferRate()

        init(commit: String) { self.commit = commit }

        mutating func take(_ news: EngineFetch.News, at now: Date = Date()) {
            switch news {
            case .begins(let total):
                (arrived, self.total, rate) = (0, total, TransferRate())
                rate.moved(0, at: now)
            case .arrived(let bytes, let moved):
                arrived += bytes
                rate.moved(moved, at: now)
            }
            bytesPerSecond = rate.bytesPerSecond(at: now)
        }
    }

    var id: EngineID { setup.builder.traits.engine }

    var wanted: String? {
        if case .version(let commit) = setup.setting, setup.versions.contains(where: { $0.commit == commit }) { return commit }
        return setup.versions.last?.commit
    }

    var isSettled: Bool { wanted.map(ready.contains) ?? false }

    var versions: [EngineVersion] {
        guard let first = setup.versions.firstIndex(where: { $0.commit == wanted }) else { return setup.versions }
        return setup.versions[..<first].filter { !isSettled && ready.contains($0.commit) } + setup.versions[first...]
    }

    var reading: String? { current ?? newestReady }

    /// Why it builds nothing now; nil while it does.
    var obstacle: Reason? {
        guard current == nil else { return nil }
        return problem ?? (setup.setting == .off ? .engineOff.with(["engine": setup.builder.traits.name]) : .engineNotSetUp)
    }

    var offer: EngineOffer? {
        current.map { EngineOffer(traits: setup.builder.traits, versions: versions.filter { ready.contains($0.commit) }, current: $0, compilers: compilers.compactMapValues { try? $0.get() }) }
    }

    var described: HostEngine {
        var found = HostEngine(traits: setup.builder.traits, versions: versions, current: current, problem: problem)
        switch current.flatMap({ compilers[$0] }) {
        case .success(let compiler): found.compiler = compiler
        case .failure(let reason): found.problem = problem ?? reason
        case nil: break
        }
        if let fetching, fetching.commit == wanted {
            (found.arrived, found.total, found.bytesPerSecond) = (fetching.arrived, fetching.total, fetching.bytesPerSecond)
            found.problem = nil
        }
        return found
    }

    mutating func settle() {
        guard setup.builder.traits.buildsOn.contains(.current) else {
            problem = .engineNotForHost
            return
        }
        if let missing = setup.missing {
            (ready, current) = ([], nil)
            problem = setup.setting == .off ? nil : missing
            return
        }
        ready = Set(setup.versions.map(\.commit).filter(setup.builder.isReady))
        guard setup.setting != .off else {
            current = nil
            problem = nil
            return
        }
        if let wanted, ready.contains(wanted) {
            current = wanted
            problem = nil
        } else if current.map(ready.contains) != true {
            current = newestReady
        }
    }

    private var newestReady: String? { setup.versions.last { ready.contains($0.commit) }?.commit }
}

public struct EngineReader: Hashable, Sendable {
    public var engine: EngineID
    public var version: String?
    public var obstacle: Reason?
}

extension BuildService {
    public func offers() -> [EngineOffer] { engines.compactMap(\.offer) }

    /// Which version of each engine reads game files and why it builds none: what a file no engine
    /// has read waits for.
    public func readers() -> [EngineReader] {
        engines.map { EngineReader(engine: $0.id, version: $0.reading, obstacle: $0.obstacle) }
    }

    public func hostEngines() -> [HostEngine] {
        engines.map(\.described)
    }

    public func use(_ setups: [EngineSetup]) -> Bool {
        let before = hostEngines()
        let wanted = engines.map(\.wanted), settings = engines.map(\.setup.setting)
        engines = setups.map { setup in
            var engine = engines.first { $0.id == setup.builder.traits.engine } ?? HostedEngine(setup: setup)
            let before = engine.wanted, missing = engine.setup.missing
            engine.setup = setup
            if engine.wanted != before || missing != setup.missing { engine.problem = nil }
            engine.settle()
            return engine
        }
        engineChanged.yield()
        guard hostEngines() != before || engines.map(\.wanted) != wanted || engines.map(\.setup.setting) != settings else { return false }
        activityChanged.yield()
        askToTidy()
        return true
    }

    /// The versions being got now.
    public var fetching: Set<String> { Set(engines.compactMap(\.fetching?.commit)) }

    /// `arriving` is called while a version comes in, `changed` when what the host can build with did.
    public func fetchEngines(arriving: @escaping @Sendable () async -> Void = {}, changed: @Sendable () async -> Void = {}) async throws(Reason) {
        var failure: Reason?
        if await readCompilers() { await changed() }
        for engine in engines where engine.setup.setting != .off && engine.setup.missing == nil && engine.setup.builder.traits.buildsOn.contains(.current) {
            let missing = engine.versions.map(\.commit).filter { !engine.ready.contains($0) }
            for commit in missing.filter({ $0 == engine.wanted }) + missing.reversed().filter({ $0 != engine.wanted }) {
                hear(nil, of: commit, for: engine.id)
                await arriving()
                do throws(Reason) {
                    let report: @Sendable (EngineFetch.News) async -> Void = { [weak self] news in
                        if await self?.hear(news, of: commit, for: engine.id) == true { await arriving() }
                    }
                    try await EngineFetch.$report.withValue(report) { () async -> Result<Void, Reason> in
                        do throws(Reason) {
                            return .success(try await engine.setup.builder.prepare(commit))
                        } catch {
                            return .failure(error)
                        }
                    }.get()
                    stopFetching(engine.id)
                    settle(engine.id)
                    await readCompilers(of: engine.id)
                    askToTidy()
                } catch {
                    failure = failure ?? error
                    stopFetching(engine.id)
                    settle(engine.id, failing: commit, because: error)
                }
                await changed()
            }
        }
        if await learnFromBuilds() { await changed() }
        failure = failure ?? engines.lazy.compactMap { engine in engine.current.flatMap { engine.compilers[$0] }?.failure }.first
        if let failure { throw failure }
    }

    /// Whether what the host says of the engine changed.
    @discardableResult
    private func hear(_ news: EngineFetch.News?, of commit: String, for id: EngineID) -> Bool {
        guard let index = engines.firstIndex(where: { $0.id == id }) else { return false }
        let before = engines[index].described
        if engines[index].fetching?.commit != commit { engines[index].fetching = HostedEngine.Fetching(commit: commit) }
        if let news { engines[index].fetching?.take(news) }
        return engines[index].described != before
    }

    private func stopFetching(_ id: EngineID) {
        guard let index = engines.firstIndex(where: { $0.id == id }) else { return }
        engines[index].fetching = nil
    }

    @discardableResult
    public func readCompilers() async -> Bool {
        var changed = false
        for engine in engines where engine.setup.builder.traits.buildsOn.contains(.current) {
            if await readCompilers(of: engine.id) { changed = true }
        }
        return changed
    }

    @discardableResult
    private func readCompilers(of id: EngineID) async -> Bool {
        guard let engine = engines.first(where: { $0.id == id }) else { return false }
        var compilers: [String: Result<Compiler, Reason>] = [:]
        for commit in engine.ready {
            do throws(Reason) {
                if let compiler = try await engine.setup.builder.compiler(at: commit) { compilers[commit] = .success(compiler) }
            } catch {
                compilers[commit] = .failure(error)
            }
        }
        guard let index = engines.firstIndex(where: { $0.id == id }), engines[index].compilers != compilers else { return false }
        engines[index].compilers = compilers
        activityChanged.yield()
        return true
    }

    private func settle(_ id: EngineID, failing commit: String? = nil, because problem: Reason? = nil) {
        guard let index = engines.firstIndex(where: { $0.id == id }) else { return }
        engines[index].settle()
        if let problem, commit == engines[index].wanted, engines[index].setup.setting != .off { engines[index].problem = problem }
        activityChanged.yield()
        engineChanged.yield()
    }

    public func checkOffered(_ manifest: BuildManifest) async throws(Reason) {
        guard !offers().contains(where: { $0.id == manifest.engine && $0.offers(manifest.engineCommit) }) else { return }
        let digest = try BuildKeys.manifestDigest(manifest)
        guard try openJob(for: digest) == nil, try await finishedArtifact(for: manifest, manifestDigest: digest) == nil else { return }
        throw Reason.engineVersionNotOffered.with(["engine": manifest.engine.rawValue, "commit": manifest.engineCommit])
    }

    func builder(for engine: EngineID) throws(Reason) -> any EngineBuilder {
        guard let found = engines.first(where: { $0.id == engine }) else { throw Reason.unknownEngine.with(["engine": engine.rawValue]) }
        return found.setup.builder
    }

    func engines(building version: Int64?, from packages: [SourceRow], offers: [EngineOffer], readers: [String: Set<EngineID>]) -> [EngineID: [DeviceClass]] {
        var devices: [EngineID: [DeviceClass]] = [:]
        for (offer, builder) in builders(taking: packages, offers: offers, readers: readers) {
            let built = builder.devices(for: TitleID(packages.first?.title ?? ""), version: version ?? 0, at: offer.current)
            if !built.isEmpty { devices[offer.id] = built }
        }
        return devices
    }

    func builders(taking packages: [SourceRow], offers: [EngineOffer], readers: [String: Set<EngineID>]) -> [(offer: EngineOffer, builder: any EngineBuilder)] {
        offers.compactMap { offer in
            guard packages.allSatisfy({ readers[$0.digest]?.contains(offer.id) == true }),
                  let builder = try? builder(for: offer.id), builder.combines(packages, at: offer.current) else { return nil }
            return (offer, builder)
        }
    }

    static func readers(_ db: Database) throws -> [String: Set<EngineID>] {
        Dictionary(grouping: try SourceEngineRow.filter(Column("reads") == true).fetchAll(db), by: \.source).mapValues { Set($0.map { EngineID($0.engine) }) }
    }
}

extension Result {
    fileprivate var failure: Failure? {
        if case .failure(let failure) = self { failure } else { nil }
    }
}
