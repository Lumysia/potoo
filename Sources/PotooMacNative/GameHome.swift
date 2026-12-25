import Foundation
import PotooInterface

/// The home folder a game is started with, so its settings, saves and logs are apart from those of
/// a copy the player runs without Potoo.
struct GameHome: Sendable {
    static let deviceSave = "device"
    static let sendsNothing = ["usage-stats-off", "build-errors-off", "crash-reports-off"]
    private static let longestName = 31

    let title: URL
    let dataFolder: String

    var url: URL { title.appendingPathComponent("home", isDirectory: true) }
    var shared: URL { url.appendingPathComponent("Library/Application Support/MacNativeGames", isDirectory: true) }
    var data: URL { shared.appendingPathComponent(dataFolder, isDirectory: true) }
    var profile: URL { data.appendingPathComponent("profile", isDirectory: true) }
    var saves: URL { profile.appendingPathComponent("save", isDirectory: true) }
    var shaderCache: URL { data.appendingPathComponent("shader-cache", isDirectory: true) }
    var logs: URL { url.appendingPathComponent("Library/Logs/MacNativeGames", isDirectory: true) }
    var exits: URL { logs.appendingPathComponent("exits.log") }
    /// The shaders a port would offer to send to its makers.
    var contribution: URL { data.appendingPathComponent("shader-list-contribution.txt") }
    /// The saves a start replaced, one generation of them.
    var previous: URL { title.appendingPathComponent("previous", isDirectory: true) }

    func prepare() throws(Reason) {
        do {
            for folder in [saves, logs] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            for name in Self.sendsNothing { try Data("off\n".utf8).write(to: shared.appendingPathComponent(name)) }
            try Data("off\n".utf8).write(to: data.appendingPathComponent(".\(contribution.lastPathComponent).upload"))
            for log in gameLogs { try FileManager.default.removeItem(at: log) }
        } catch {
            throw Reason(error)
        }
    }

    var gameLogs: [URL] {
        let manager = FileManager.default
        let all = [logs, data, data.appendingPathComponent("logs", isDirectory: true)].flatMap { folder in
            (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        }
        return all.filter { $0.pathExtension == "log" && $0.lastPathComponent != exits.lastPathComponent }
    }

    func write(_ users: [(id: String, name: String)], playing: String) throws(Reason) {
        let rows = users.map { "\($0.id == playing ? "*" : "")\($0.id)\t\(Self.name($0.name))\n" }
        do {
            try Data(rows.joined().utf8).write(to: profile.appendingPathComponent("users.txt"), options: .atomic)
            try Self.account(playing).write(to: profile.appendingPathComponent("account.uid"), options: .atomic)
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

    static func account(_ id: String) -> Data {
        let halves = [id.suffix(16), id.prefix(16)].map { (UInt64($0, radix: 16) ?? 0).littleEndian }
        return halves.withUnsafeBytes { Data($0) }
    }
}
