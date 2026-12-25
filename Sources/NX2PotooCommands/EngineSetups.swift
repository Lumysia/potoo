import Foundation
import MacNativeBuild
import NXNativeBuild
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import S2ArmBuild
import Synchronization

/// An engine this program can build with: from a setup somebody wrote by hand, or by getting all it
/// needs itself.
struct EngineAdapter: Sendable {
    let engine: EngineID
    /// What a host whose versions nobody wrote down offers.
    let versions: [EngineVersion]
    let setUp: @Sendable (_ setup: URL, _ output: URL) throws(Reason) -> any EngineBuilder
    let getting: @Sendable (_ keys: String, _ output: URL) -> any EngineBuilder

    /// Adding an engine is one entry here and its adapter.
    static let all = [
        EngineAdapter(engine: NXNativeBuilder.id, versions: NXNativeConfig.versions) { setup, output throws(Reason) in
            NXNativeBuilder(config: try .read(setup), root: output)
        } getting: { NXNativeBuilder(config: .recipe(keys: $0, root: $1), root: $1) },
        EngineAdapter(engine: MacNativeBuilder.id, versions: MacNativeConfig.versions) { setup, output throws(Reason) in
            MacNativeBuilder(config: try .read(setup), root: output)
        } getting: { MacNativeBuilder(config: .recipe(keys: $0, root: $1), root: $1) },
        EngineAdapter(engine: S2ArmBuilder.id, versions: S2ArmConfig.versions) { setup, output throws(Reason) in
            S2ArmBuilder(config: try .read(setup), root: output)
        } getting: { S2ArmBuilder(config: .recipe(keys: $0), root: $1) },
    ]
}

/// Every engine as a host has it, keeping an engine's adapter while its setup stays the same.
final class EngineSetups: Sendable {
    private struct Read {
        /// Nil when nobody set the engine up by hand.
        var setup: Data?
        var builder: any EngineBuilder
    }

    private let home: URL
    private let output: URL
    private let keys: URL?
    private let builders = Mutex<[EngineID: Read]>([:])

    /// `keys` are what an engine reads games with when no setup names its own.
    init(home: URL, output: URL, keys: URL?) {
        self.home = home
        self.output = output
        self.keys = keys
    }

    func read(_ settings: LocalHostSettings?) throws(Reason) -> [EngineSetup] {
        var setups: [EngineSetup] = []
        for adapter in EngineAdapter.all {
            let folder = EngineFolder(engine: adapter.engine, in: home)
            let setup = try? Data(contentsOf: folder.setup)
            let builder: any EngineBuilder
            if let known = builders.withLock({ $0[adapter.engine] }), known.setup == setup {
                builder = known.builder
            } else {
                builder = setup == nil ? adapter.getting(keys?.path ?? "", output) : try adapter.setUp(folder.setup, output)
                builders.withLock { $0[adapter.engine] = Read(setup: setup, builder: builder) }
            }
            let hasKeys = setup != nil || keys.map { FileManager.default.fileExists(atPath: $0.path) } == true
            setups.append(EngineSetup(
                builder: builder,
                versions: try folder.versions.read() ?? adapter.versions,
                setting: (settings ?? LocalHostSettings()).setting(for: adapter.engine, in: home),
                missing: hasKeys ? nil : .consoleKeysNeeded
            ))
        }
        return setups
    }
}
