import Foundation
import GRDB
import PotooInterface

/// An engine set up on this machine: what builds with it, its versions, oldest first, and what the
/// owner chose for it.
public struct EngineSetup: Sendable {
    public var builder: any EngineBuilder
    public var versions: [EngineVersion]
    public var setting: EngineSwitch
    /// What the owner has to give before the engine can do anything.
    public var missing: Reason?

    public init(builder: any EngineBuilder, versions: [EngineVersion], setting: EngineSwitch = .newest, missing: Reason? = nil) {
        self.builder = builder
        self.versions = versions
        self.setting = setting
        self.missing = missing
    }

    /// Adds `commit` as the engine's newest version, named as upstream's when it is upstream's own.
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

    var id: EngineID { setup.builder.traits.engine }

    var wanted: String? {
        if case .version(let commit) = setup.setting, setup.versions.contains(where: { $0.commit == commit }) { return commit }
        return setup.versions.last?.commit
    }

    /// The version that reads game files, which an engine that is off does too.
    var reading: String? { current ?? newestReady }

    var offer: EngineOffer? {
        current.map { EngineOffer(traits: setup.builder.traits, versions: setup.versions.filter { ready.contains($0.commit) }, current: $0, compilers: compilers.compactMapValues { try? $0.get() }) }
    }

    var described: HostEngine {
        var found = HostEngine(traits: setup.builder.traits, versions: setup.versions, current: current, problem: problem)
        switch current.flatMap({ compilers[$0] }) {
        case .success(let compiler): found.compiler = compiler
        case .failure(let reason): found.problem = problem ?? reason
        case nil: break
        }
        return found
    }

    /// An engine goes on with the version it had until the one its owner wants is there.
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

extension BuildService {
    public func offers() -> [EngineOffer] { engines.compactMap(\.offer) }

    public func hostEngines() -> [HostEngine] {
        engines.map(\.described)
    }

    /// Takes up changed setups without disturbing any build: what is queued or running goes on with
    /// the version it was asked for. False when nothing changed.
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
        guard hostEngines() != before || engines.map(\.wanted) != wanted || engines.map(\.setup.setting) != settings else { return false }
        activityChanged.yield()
        return true
    }

    /// Fetches the versions that aren't here yet, for each engine the one its owner wants first.
    /// Throws the first problem after trying them all.
    public func fetchEngines(changed: @Sendable () async -> Void = {}) async throws(Reason) {
        var failure: Reason?
        if await readCompilers() { await changed() }
        for engine in engines where engine.setup.setting != .off && engine.setup.missing == nil && engine.setup.builder.traits.buildsOn.contains(.current) {
            let missing = engine.setup.versions.map(\.commit).filter { !engine.ready.contains($0) }
            for commit in missing.filter({ $0 == engine.wanted }) + missing.reversed().filter({ $0 != engine.wanted }) {
                do throws(Reason) {
                    try await engine.setup.builder.prepare(commit)
                    settle(engine.id)
                    await readCompilers(of: engine.id)
                } catch {
                    failure = failure ?? error
                    settle(engine.id, failing: commit, because: error)
                }
                await changed()
            }
        }
        failure = failure ?? engines.lazy.compactMap { engine in engine.current.flatMap { engine.compilers[$0] }?.failure }.first
        if let failure { throw failure }
    }

    /// Asks which compiler each engine version here builds with, now that one may have come or gone.
    /// Nothing is built for it: a device sees a newer one as an update. False when nothing changed.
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
    }

    /// Whether a friend may have this build: the host offers its engine version, or has the build or
    /// is making it anyway.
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

    func engines(building version: SourceRow, over base: SourceRow, offers: [EngineOffer], readers: [String: Set<EngineID>]) -> [EngineID: [DeviceClass]] {
        var devices: [EngineID: [DeviceClass]] = [:]
        for offer in offers where [version, base].allSatisfy({ readers[$0.digest]?.contains(offer.id) == true }) {
            guard let builder = try? builder(for: offer.id) else { continue }
            let built = builder.devices(for: TitleID(base.title ?? ""), version: version.version ?? 0, at: offer.current)
            if !built.isEmpty { devices[offer.id] = built }
        }
        return devices
    }

    /// The engines that read each game file, of those asked about it.
    static func readers(_ db: Database) throws -> [String: Set<EngineID>] {
        Dictionary(grouping: try SourceEngineRow.filter(Column("reads") == true).fetchAll(db), by: \.source).mapValues { Set($0.map { EngineID($0.engine) }) }
    }
}

extension Result {
    fileprivate var failure: Failure? {
        if case .failure(let failure) = self { failure } else { nil }
    }
}
