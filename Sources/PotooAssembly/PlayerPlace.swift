import Foundation
import PotooInterface

nonisolated struct PlayerPlace: Sendable {
    let root: URL
    let player: PlayerID

    static func players(in root: URL) -> URL {
        root.appendingPathComponent("Players", isDirectory: true)
    }

    static func libraries(in root: URL) -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: players(in: root), includingPropertiesForKeys: nil)) ?? []
        return folders.map { PlayerPlace(root: root, player: PlayerID($0.lastPathComponent)).databases.appendingPathComponent("library.sqlite") }
    }

    var folder: URL {
        Self.players(in: root).appendingPathComponent(player.rawValue, isDirectory: true)
    }

    var databases: URL {
        folder.appendingPathComponent("Databases", isDirectory: true)
    }

    var burrowFolder: URL {
        root.appendingPathComponent("Burrow", isDirectory: true)
    }

    var identityName: String { player.rawValue }

    var identityFolder: URL {
        burrowFolder.appendingPathComponent(identityName, isDirectory: true)
    }

    var holdsFileSecrets: Bool {
        let secrets = identityFolder.appendingPathComponent("secrets", isDirectory: true).appendingPathComponent(identityName, isDirectory: true)
        return !((try? FileManager.default.contentsOfDirectory(atPath: secrets.path)) ?? []).isEmpty
    }

    /// The player's online identity must have been forgotten through Burrow first, which also
    /// clears its secrets.
    func erase() throws(Reason) {
        for folder in [folder, identityFolder] where FileManager.default.fileExists(atPath: folder.path) {
            do {
                try FileManager.default.removeItem(at: folder)
            } catch {
                throw Reason(error)
            }
        }
    }
}
