import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

/// The home folder a game is started with, so its settings, saves and logs are apart from those of
/// a copy the player runs without Potoo.
struct MacNativeHome: GameAppHome {
    static let deviceSave = "device"
    static let sendsNothing = ["usage-stats-off", "build-errors-off", "crash-reports-off"]
    private static let longestName = 31

    let title: URL
    let name: String
    let firstFrame = "first presented frame"
    let quitsWhenAsked = true
    let keepsSavesWhole = false

    var url: URL { title.appendingPathComponent("home", isDirectory: true) }
    var shared: URL { url.appendingPathComponent("Library/Application Support/MacNativeGames", isDirectory: true) }
    var data: URL { shared.appendingPathComponent(name, isDirectory: true) }
    var profile: URL { data.appendingPathComponent("profile", isDirectory: true) }
    var saves: URL { profile.appendingPathComponent("save", isDirectory: true) }
    var shaderCache: URL { data.appendingPathComponent("shader-cache", isDirectory: true) }
    var logFolder: URL { url.appendingPathComponent("Library/Logs/MacNativeGames", isDirectory: true) }
    var exits: URL { logFolder.appendingPathComponent("exits.log") }
    /// The shaders a port would offer to send to its makers.
    var contribution: URL { data.appendingPathComponent("shader-list-contribution.txt") }
    var previous: URL { title.appendingPathComponent("previous", isDirectory: true) }

    func prepare() throws(Reason) {
        do {
            for folder in [saves, logFolder] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            for name in Self.sendsNothing { try Data("off\n".utf8).write(to: shared.appendingPathComponent(name)) }
            try Data("off\n".utf8).write(to: data.appendingPathComponent(".\(contribution.lastPathComponent).upload"))
            for log in logs { try FileManager.default.removeItem(at: log) }
        } catch {
            throw Reason(error)
        }
    }

    func live(_ save: PlayedSave) -> URL? {
        saves.appendingPathComponent(save.folder, isDirectory: true)
    }

    func refusedSave() -> String? { nil }

    func exit(of pid: Int32) -> ExitRecord? {
        ExitLedger.exit(of: pid, in: exits)
    }

    var logs: [URL] {
        let manager = FileManager.default
        let all = [logFolder, data, data.appendingPathComponent("logs", isDirectory: true)].flatMap { folder in
            (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        }
        return all.filter { $0.pathExtension == "log" && $0.lastPathComponent != exits.lastPathComponent }
    }

    func write(_ players: [GamePlayer]) throws(Reason) {
        let rows = players.map { "\($0.isPlaying ? "*" : "")\($0.id)\t\(Self.name($0.name))\n" }
        do {
            try Data(rows.joined().utf8).write(to: profile.appendingPathComponent("users.txt"), options: .atomic)
            try GamePlayer.bytes(of: players.first(where: \.isPlaying)?.id ?? "").write(to: profile.appendingPathComponent("account.uid"), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    private static func name(_ name: String) -> String {
        var kept = ""
        for character in name where !character.isNewline && character != "\t" {
            guard kept.utf8.count + character.utf8.count <= longestName else { break }
            kept.append(character)
        }
        return kept.isEmpty ? "Player" : kept
    }
}
