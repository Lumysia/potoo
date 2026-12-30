import Foundation
import PotooICloud
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooSaveSync

extension KeptHere {
    package init(_ games: any FollowedGames, saves: any SharedSaves, launcher: any GameLauncher = ChildGames()) {
        self.init(SessionKeeping(games, saves: saves, history: HistoryWriter(ICloudFiles()), launcher: launcher))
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
