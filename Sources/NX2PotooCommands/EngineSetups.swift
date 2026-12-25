import Foundation
import MacNativeBuild
import NXNativeBuild
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import S2ArmBuild
import Synchronization

/// The engines this program can build with. Adding one is one line here and its adapter.
enum EngineAdapters {
    static let all: [(engine: EngineID, make: @Sendable (_ setup: URL, _ output: URL) throws(Reason) -> any EngineBuilder)] = [
        (NXNativeBuilder.id, { setup, output throws(Reason) in NXNativeBuilder(config: try .read(setup), root: output) }),
        (MacNativeBuilder.id, { setup, output throws(Reason) in MacNativeBuilder(config: try .read(setup), root: output) }),
        (S2ArmBuilder.id, { setup, output throws(Reason) in S2ArmBuilder(config: try .read(setup), root: output) }),
    ]
}

/// Reads the engines set up in a host's home, keeping an engine's adapter while its setup stays the
/// same.
final class EngineSetups: Sendable {
    private struct Read {
        var setup: Data
        var builder: any EngineBuilder
    }

    private let home: URL
    private let output: URL
    private let builders = Mutex<[EngineID: Read]>([:])

    init(home: URL, output: URL) {
        self.home = home
        self.output = output
    }

    func read(_ settings: LocalHostSettings?) throws(Reason) -> [EngineSetup] {
        var setups: [EngineSetup] = []
        for (engine, make) in EngineAdapters.all {
            let folder = EngineFolder(engine: engine, in: home)
            guard let data = try? Data(contentsOf: folder.setup) else { continue }
            let known = builders.withLock { $0[engine] }
            let builder: any EngineBuilder
            if let known, known.setup == data {
                builder = known.builder
            } else {
                builder = try make(folder.setup, output)
                builders.withLock { $0[engine] = Read(setup: data, builder: builder) }
            }
            setups.append(EngineSetup(builder: builder, versions: try folder.versions.read() ?? [], setting: settings?.setting(for: engine) ?? .newest))
        }
        return setups
    }
}
