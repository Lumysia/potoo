import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

/// What a PSP game leaves on this device. Every player has a memory stick of their own.
struct PSPHome: GameAppHome {
    static let shown = "first frame", ended = "ended", failed = "failed: "

    let title: URL
    let name = ""
    let firstFrame = Self.shown
    let quitsWhenAsked = true
    let keepsSavesWhole = false

    var saves: URL { title.appendingPathComponent("saves", isDirectory: true) }
    var previous: URL { title.appendingPathComponent("previous", isDirectory: true) }
    var data: URL { title.appendingPathComponent("data", isDirectory: true) }
    var config: URL { title.appendingPathComponent("game.json") }
    var log: URL { title.appendingPathComponent("game.log") }
    var logs: [URL] { [log] }

    func memory(of user: String) -> URL { saves.appendingPathComponent(user, isDirectory: true) }

    static func saveFolder(of user: String) -> String { "\(user)/PSP/SAVEDATA" }

    func prepare() throws(Reason) {
        do {
            for folder in [saves, data] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            if FileManager.default.fileExists(atPath: log.path) { try FileManager.default.removeItem(at: log) }
        } catch {
            throw Reason(error)
        }
    }

    func live(_ save: PlayedSave) -> URL? {
        saves.appendingPathComponent(save.folder, isDirectory: true)
    }

    func refusedSave() -> String? { nil }

    /// Its last line tells that everything is saved and stopped.
    func exit(of pid: Int32) -> ExitRecord? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n")
        guard lines.contains(where: { $0 == Self.ended }) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: log.path)[.modificationDate] as? Date) ?? Date()
        return ExitRecord(kind: .exited, status: lines.contains { $0.hasPrefix(Self.failed) } ? 1 : 0, at: at)
    }
}
