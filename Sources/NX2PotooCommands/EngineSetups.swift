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
import TribesPadBuild

struct EngineAdapter: Sendable {
    let engine: EngineID
    let newest: @Sendable () async throws(Reason) -> EngineRelease
    let setUp: @Sendable (_ setup: URL, _ output: URL, _ tools: HostTools) throws(Reason) -> any EngineBuilder
    let released: @Sendable (_ releases: [EngineRelease], _ keys: String, _ output: URL, _ tools: HostTools) -> any EngineBuilder

    static let all = [
        EngineAdapter(engine: NXNativeBuilder.id) { () throws(Reason) in
            try await NXNativeConfig.newest(of: NXNativeConfig.releases)
        } setUp: { setup, output, _ throws(Reason) in
            NXNativeBuilder(config: try .read(setup), root: output)
        } released: { NXNativeBuilder(config: .released($0, keys: $1, root: $2, tools: $3), root: $2) },
        EngineAdapter(engine: MacNativeBuilder.id) { () throws(Reason) in
            try await MacNativeConfig.newest(of: MacNativeConfig.releases)
        } setUp: { setup, output, _ throws(Reason) in
            MacNativeBuilder(config: try .read(setup), root: output)
        } released: { MacNativeBuilder(config: .released($0, keys: $1, root: $2, tools: $3), root: $2) },
        EngineAdapter(engine: S2ArmBuilder.id) { () throws(Reason) in
            try await S2ArmConfig.newest(of: S2ArmConfig.releases)
        } setUp: { setup, output, _ throws(Reason) in
            S2ArmBuilder(config: try .read(setup), root: output)
        } released: { releases, keys, output, _ in S2ArmBuilder(config: .released(releases, keys: keys), root: output) },
        EngineAdapter(engine: PSPBuilder.id) { () throws(Reason) in
            try await PSPConfig.newest(of: PSPConfig.releases)
        } setUp: { setup, output, _ throws(Reason) in
            PSPBuilder(config: try .read(setup), root: output)
        } released: { releases, _, output, _ in PSPBuilder(config: .released(releases), root: output) },
        EngineAdapter(engine: TribesPadBuilder.id) { () throws(Reason) in
            try await TribesPadConfig.newest(of: TribesPadConfig.releases)
        } setUp: { setup, _, tools throws(Reason) in
            TribesPadBuilder(config: try .read(setup), tools: tools)
        } released: { releases, _, _, tools in TribesPadBuilder(config: .released(releases), tools: tools) },
    ]
}

extension EngineFolder {
    /// The releases the host uses or offers, oldest first.
    var releases: StoredFile<[EngineRelease]> { StoredFile(url.appending(path: "releases.json")) }
    /// Somebody chose its versions by hand, so its releases aren't followed.
    var isKeptByHand: Bool { isSetUp || versions.exists }
}

final class EngineSetups: Sendable {
    static let day: Duration = .seconds(24 * 3600)

    private struct Known {
        var setup: Data?
        var releases: [EngineRelease]
        var builder: any EngineBuilder
    }

    private struct State {
        var builders: [EngineID: Known] = [:]
        var asked: [EngineID: ContinuousClock.Instant] = [:]
        var problems: [EngineID: Reason] = [:]
    }

    private let home: URL
    private let output: URL
    private let keys: URL?
    private let tools: HostTools
    private let adapters: [EngineAdapter]
    private let state = Mutex(State())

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
            builder = setup == nil ? adapter.released(releases, keys?.path ?? "", output, tools) : try adapter.setUp(folder.setup, output, tools)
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

    /// Asks for newer releases of the engines that are on, unless it did so less than `age` ago.
    /// Throws why one couldn't be asked; the host goes on with the releases it has.
    func refresh(_ settings: LocalHostSettings?, after age: Duration = day) async throws(Reason) {
        var failure: Reason?
        for adapter in adapters {
            let folder = EngineFolder(engine: adapter.engine, in: home)
            let isDue = state.withLock { $0.asked[adapter.engine].map { $0.duration(to: .now) >= age } ?? true }
            guard isDue, !folder.isKeptByHand else { continue }
            let setup = try read(adapter, settings)
            guard setup.setting != .off, setup.builder.traits.buildsOn.contains(.current) else { continue }
            do throws(Reason) {
                let newest = try await adapter.newest(), known = try folder.releases.read() ?? []
                let previous = known.map(\.version.commit).last { $0 != newest.version.commit && setup.builder.isReady($0) }
                let releases = known.adding(newest) { setup.setting == .version(commit: $0) || $0 == previous }
                if releases != known {
                    try folder.releases.write(releases)
                    try releases.removeSpareTools(of: known, for: adapter.engine, in: tools.engines)
                }
                state.withLock { ($0.asked[adapter.engine], $0.problems[adapter.engine]) = (.now, nil) }
            } catch {
                state.withLock { $0.problems[adapter.engine] = error }
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
    }
}
