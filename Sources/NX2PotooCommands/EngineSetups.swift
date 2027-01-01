import EngineTools
import Foundation
import MacNativeBuild
import NXNativeBuild
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PSPBuild
import S2ArmBuild
import Synchronization

struct EngineAdapter: Sendable {
    let engine: EngineID
    let newest: @Sendable (_ shadersToKeep: EngineRelease?) async throws(Reason) -> EngineRelease
    let setUp: @Sendable (_ setup: URL, _ output: URL) throws(Reason) -> any EngineBuilder
    let released: @Sendable (_ releases: [EngineRelease], _ keys: String, _ output: URL, _ tools: HostTools) -> any EngineBuilder

    static let all = [
        EngineAdapter(engine: NXNativeBuilder.id) { current throws(Reason) in
            try await NXNativeConfig.newest(of: NXNativeConfig.releases, withShadersOf: current)
        } setUp: { setup, output throws(Reason) in
            NXNativeBuilder(config: try .read(setup), root: output)
        } released: { NXNativeBuilder(config: .released($0, keys: $1, root: $2, tools: $3), root: $2) },
        EngineAdapter(engine: MacNativeBuilder.id) { _ throws(Reason) in
            try await MacNativeConfig.newest(of: MacNativeConfig.releases)
        } setUp: { setup, output throws(Reason) in
            MacNativeBuilder(config: try .read(setup), root: output)
        } released: { MacNativeBuilder(config: .released($0, keys: $1, root: $2, tools: $3), root: $2) },
        EngineAdapter(engine: S2ArmBuilder.id) { _ throws(Reason) in
            try await S2ArmConfig.newest(of: S2ArmConfig.releases)
        } setUp: { setup, output throws(Reason) in
            S2ArmBuilder(config: try .read(setup), root: output)
        } released: { releases, keys, output, _ in S2ArmBuilder(config: .released(releases, keys: keys), root: output) },
        EngineAdapter(engine: PSPBuilder.id) { _ throws(Reason) in
            try await PSPConfig.newest(of: PSPConfig.releases)
        } setUp: { setup, output throws(Reason) in
            PSPBuilder(config: try .read(setup), root: output)
        } released: { releases, _, output, _ in PSPBuilder(config: .released(releases), root: output) },
    ]
}

extension EngineFolder {
    /// The releases the host uses or offers, oldest first.
    var releases: StoredFile<[EngineRelease]> { StoredFile(url.appending(path: "releases.json")) }
    var newShaders: StoredFile<Date> { StoredFile(url.appending(path: "new-shaders.json")) }
    /// Somebody chose its versions by hand, so its releases aren't followed.
    var isKeptByHand: Bool { isSetUp || versions.exists }
}

final class EngineSetups: Sendable {
    private struct Known {
        var setup: Data?
        var releases: [EngineRelease]
        var builder: any EngineBuilder
    }

    private struct State {
        var builders: [EngineID: Known] = [:]
        var isAsked = false
        var problems: [EngineID: Reason] = [:]
    }

    private let home: URL
    private let output: URL
    private let keys: URL?
    private let tools: HostTools
    private let adapters: [EngineAdapter]
    private let state = Mutex(State())
    private let asking = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))

    init(home: URL, output: URL, keys: URL?, tools: HostTools, adapters: [EngineAdapter] = EngineAdapter.all) {
        self.home = home
        self.output = output
        self.keys = keys
        self.tools = tools
        self.adapters = adapters
    }

    func read(_ settings: LocalHostSettings?) throws(Reason) -> [EngineSetup] {
        var setups: [EngineSetup] = []
        for adapter in adapters { setups.append(try read(adapter, settings)) }
        return setups
    }

    private func read(_ adapter: EngineAdapter, _ settings: LocalHostSettings?) throws(Reason) -> EngineSetup {
        let folder = EngineFolder(engine: adapter.engine, in: home)
        let setup = try? Data(contentsOf: folder.setup), releases = try folder.releases.read() ?? []
        let builder: any EngineBuilder
        if let known = state.withLock({ $0.builders[adapter.engine] }), known.setup == setup, known.releases == releases {
            builder = known.builder
        } else {
            builder = setup == nil ? adapter.released(releases, keys?.path ?? "", output, tools) : try adapter.setUp(folder.setup, output)
            state.withLock { $0.builders[adapter.engine] = Known(setup: setup, releases: releases, builder: builder) }
        }
        let hasKeys = setup != nil || !builder.needsConsoleKeys || keys.map { FileManager.default.fileExists(atPath: $0.path) } == true
        let versions = try folder.versions.read() ?? releases.map(\.version)
        return EngineSetup(
            builder: builder,
            versions: versions,
            setting: (settings ?? LocalHostSettings()).setting(for: adapter.engine, in: home),
            missing: hasKeys ? (versions.isEmpty ? state.withLock { $0.problems[adapter.engine] } : nil) : .consoleKeysNeeded
        )
    }

    /// One element whenever a person wants to know now whether there are newer engines.
    var requests: AsyncStream<Void> { asking.stream }

    /// The next `refresh` asks for every engine.
    func checkNow() {
        state.withLock { $0.isAsked = true }
        asking.continuation.yield()
    }

    /// The engines that follow their releases, also those that are off, so that their owner sees which
    /// version turning one on gets.
    private func followed(_ settings: LocalHostSettings?) throws(Reason) -> [(adapter: EngineAdapter, setup: EngineSetup)] {
        var followed: [(adapter: EngineAdapter, setup: EngineSetup)] = []
        for adapter in adapters where !EngineFolder(engine: adapter.engine, in: home).isKeptByHand {
            let setup = try read(adapter, settings)
            if setup.builder.traits.buildsOn.contains(.current) { followed.append((adapter, setup)) }
        }
        return followed
    }

    private func lastCheck(of engine: EngineID) -> Date? {
        try? EngineFolder(engine: engine, in: home).lastCheck.read()
    }

    /// The release whose shaders the host goes on with; nil when it may take new ones, also while it
    /// has nothing it could go on with.
    private func shadersToKeep(_ releases: [EngineRelease], of builder: any EngineBuilder, in folder: EngineFolder) throws(Reason) -> EngineRelease? {
        guard let newest = releases.last, builder.isReady(newest.version.commit), let taken = try folder.newShaders.read(), taken <= .now, taken.addingTimeInterval(7 * 24 * 3600) > .now else { return nil }
        return newest
    }

    /// When an engine is next asked about by itself: at once while it never was, and never when its owner asks for updates by hand.
    private func nextCheck(of engine: EngineID, _ settings: LocalHostSettings?) -> Date? {
        guard let last = lastCheck(of: engine), last <= .now else { return .distantPast }
        return (settings?.engineUpdates ?? .daily).interval.map(last.addingTimeInterval)
    }

    /// When the host next has to `refresh`, nil when only a person makes it.
    func nextCheck(_ settings: LocalHostSettings?) throws(Reason) -> Date? {
        try followed(settings).compactMap { nextCheck(of: $0.adapter.engine, settings) }.min()
    }

    func check(_ settings: LocalHostSettings?) throws(Reason) -> EngineCheck {
        let engines = try followed(settings).filter { $0.setup.setting != .off }.map(\.adapter.engine), checks = engines.compactMap(lastCheck)
        let problems = state.withLock { $0.problems }
        return EngineCheck(
            last: checks.count == engines.count ? checks.min() : nil,
            problem: engines.lazy.compactMap { problems[$0] }.first
        )
    }

    /// Asks for newer releases of the engines that are due, or of all of them when a person `asked`.
    /// Throws why one that is on couldn't be asked; the host goes on with the releases it has, and
    /// with those it is `fetching`.
    func refresh(_ settings: LocalHostSettings?, asked: Bool = false, fetching: Set<String> = []) async throws(Reason) {
        let isAsked = state.withLock { state in
            defer { state.isAsked = false }
            return asked || state.isAsked
        }
        var failure: Reason?
        for (adapter, setup) in try followed(settings) {
            guard isAsked || nextCheck(of: adapter.engine, settings).map({ $0 <= .now }) == true else { continue }
            let folder = EngineFolder(engine: adapter.engine, in: home)
            do throws(Reason) {
                let known = try folder.releases.read() ?? []
                let newest = try await adapter.newest(try shadersToKeep(known, of: setup.builder, in: folder))
                let previous = known.map(\.version.commit).last { $0 != newest.version.commit && setup.builder.isReady($0) }
                let releases = known.adding(newest) { setup.setting == .version(commit: $0) || $0 == previous || fetching.contains($0) }
                if releases != known {
                    try folder.releases.write(releases)
                    if newest.shaders != known.last?.shaders { try folder.newShaders.write(.now) }
                    try releases.removeSpareTools(of: known, for: adapter.engine, in: tools.engines)
                }
                try folder.lastCheck.write(.now)
                state.withLock { $0.problems[adapter.engine] = nil }
            } catch {
                state.withLock { $0.problems[adapter.engine] = error }
                if setup.setting != .off { failure = failure ?? error }
            }
        }
        if let failure { throw failure }
    }
}
