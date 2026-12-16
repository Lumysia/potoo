import Foundation
import PotooInterface

/// Where a device keeps its data: the device's own stores at the root, and each player's beside
/// them under `Players`, so removing a player is removing one folder.
nonisolated struct PlayerPlace: Sendable {
    let root: URL
    let player: PlayerID

    static func players(in root: URL) -> URL {
        root.appendingPathComponent("Players", isDirectory: true)
    }

    /// Every player folder's library database, for the one-time move to the device's library.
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

    /// Burrow keeps every identity in one folder, each under its name; the player's id is it.
    var burrowFolder: URL {
        root.appendingPathComponent("Burrow", isDirectory: true)
    }

    var identityName: String { player.rawValue }

    var identityFolder: URL {
        burrowFolder.appendingPathComponent(identityName, isDirectory: true)
    }

    /// Whether this player's identity keeps its secrets in Burrow's own files beside its
    /// database, as a build that couldn't use the Keychain made it. Such an identity is opened
    /// from those files by every later build, however it is signed.
    var holdsFileSecrets: Bool {
        let secrets = identityFolder.appendingPathComponent("secrets", isDirectory: true).appendingPathComponent(identityName, isDirectory: true)
        return !((try? FileManager.default.contentsOfDirectory(atPath: secrets.path)) ?? []).isEmpty
    }

    /// Removes everything this player had on the device. Their online identity must have been
    /// forgotten through Burrow first, which also clears its secrets.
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
