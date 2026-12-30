import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping

/// What Tribes 2 leaves on this device.
///
/// The game is installed once, in `storage`, and reads one player's prefs there: controls, warriors
/// and options, which are all it keeps. They have to lie in that folder itself, since it follows no
/// links, so the player's own are moved in before each start.
struct TribesPadHome: GameAppHome {
    private static let ended = "TribesPad: original process shutdown completed, code="

    let title: URL
    let name = ""
    let firstFrame = "TribesPad: first frame"
    let quitsWhenAsked = true
    let keepsSavesWhole = false

    var storage: URL { title.appendingPathComponent("storage", isDirectory: true) }
    var prefs: URL { storage.appendingPathComponent("Game/base/prefs", isDirectory: true) }
    var saves: URL { title.appendingPathComponent("saves", isDirectory: true) }
    var previous: URL { title.appendingPathComponent("previous", isDirectory: true) }
    var log: URL { title.appendingPathComponent("game.log") }
    var logs: [URL] { [log] }

    func prepare() throws(Reason) {
        let manager = FileManager.default
        do {
            if manager.fileExists(atPath: prefs.path) {
                if manager.fileExists(atPath: previous.path) { try manager.removeItem(at: previous) }
                try manager.createDirectory(at: previous, withIntermediateDirectories: true)
                try manager.moveItem(at: prefs, to: previous.appendingPathComponent(prefs.lastPathComponent, isDirectory: true))
            }
            for old in [saves, log] where manager.fileExists(atPath: old.path) { try manager.removeItem(at: old) }
            for folder in [saves, storage] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        } catch {
            throw Reason(error)
        }
    }

    /// `new` is what somebody without a save starts with.
    func layPrefs(of player: String, orNew new: URL) throws(Reason) {
        let manager = FileManager.default, saved = saves.appendingPathComponent(player, isDirectory: true)
        do {
            try manager.createDirectory(at: prefs.deletingLastPathComponent(), withIntermediateDirectories: true)
            if manager.fileExists(atPath: prefs.path) { try manager.removeItem(at: prefs) }
            if manager.fileExists(atPath: saved.path) {
                try manager.moveItem(at: saved, to: prefs)
            } else if manager.fileExists(atPath: new.path) {
                try manager.copyItem(at: new, to: prefs)
            } else {
                try manager.createDirectory(at: prefs, withIntermediateDirectories: true)
            }
        } catch {
            throw Reason(error)
        }
    }

    func live(_ save: PlayedSave) -> URL? { prefs }

    func refusedSave() -> String? { nil }

    func exit(of pid: Int32) -> ExitRecord? {
        guard let text = try? String(decoding: Data(contentsOf: log), as: UTF8.self) else { return nil }
        guard let line = text.split(separator: "\n").last(where: { $0.hasPrefix(Self.ended) }), let status = Int32(line.dropFirst(Self.ended.count)) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: log.path)[.modificationDate] as? Date) ?? Date()
        return ExitRecord(kind: .exited, status: status, at: at)
    }
}
