import Foundation
import PotooICloud
import PotooInterface
import PotooNxnative
import PotooSaveSync

/// Looks after a game in the test's own process, over saves only that process has.
package struct KeptHere: SessionKeeper {
    private let keeping: SessionKeeping

    package init(_ games: any FollowedGames, saves: any SharedSaves) {
        keeping = SessionKeeping(games, saves: saves, history: HistoryWriter(ICloudFiles()))
    }

    package func start(_ folder: SessionFolder, of engine: EngineID, held: FileHandle) async throws(Reason) {
        let mine = FileHandle(fileDescriptor: dup(held.fileDescriptor), closeOnDealloc: true)
        let last = try await keeping.start(folder)
        Task {
            await last.value
            AliveLock.letGo(mine)
        }
    }
}

extension KeeperProgram {
    /// The program built beside the tests, as Potoo's is beside Potoo.
    package static func standIn(in root: URL) -> KeeperProgram {
        let folders = [Bundle(for: ShelfOfSaves.self), .main].map(\.bundleURL).flatMap { [$0, $0.deletingLastPathComponent()] }
        let programs = folders.map { $0.appendingPathComponent("session-stand-in") }
        return KeeperProgram(programs.first { FileManager.default.isExecutableFile(atPath: $0.path) } ?? programs[0], places: NxnativeStandIn.places(in: root))
    }
}
