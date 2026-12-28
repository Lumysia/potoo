import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

/// Looks after a game in the test's own process, over saves only that process has.
struct KeptHere: SessionKeeper {
    let keeper: GameKeeper

    func start(_ folder: SessionFolder, of engine: EngineID, held: FileHandle) async throws(Reason) {
        let mine = FileHandle(fileDescriptor: dup(held.fileDescriptor), closeOnDealloc: true)
        let last = try await keeper.start(folder)
        Task {
            await last.value
            try? mine.close()
        }
    }
}

extension KeeperProgram {
    /// The program built beside the tests, as Potoo's is beside Potoo.
    static func standIn(in root: URL) -> KeeperProgram {
        let bundles = Bundle.allBundles.map(\.bundleURL) + [Bundle.main.bundleURL]
        let folders = bundles.flatMap { [$0, $0.deletingLastPathComponent()] }
        let programs = folders.map { $0.appendingPathComponent("session-stand-in") }
        return KeeperProgram(programs.first { FileManager.default.isExecutableFile(atPath: $0.path) } ?? programs[0], places: NxnativeStandIn.places(in: root))
    }
}
