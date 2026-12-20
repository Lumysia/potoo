import Foundation
import PotooInterface

/// The engine's list of a game's users (`<DM_SAVE>.users`): which slots exist and their names,
/// so the game's own user picker and local multiplayer offer the device's players. Written
/// before each session from the players, so a slot never falls back to the first user because
/// the engine hadn't heard of it.
enum UsersRegistry {
    /// The registry for `users`; nil leaves the engine's own. The engine reads a registry only
    /// when it lists slot 1, so slot 1 is listed even while no player has it.
    static func text(_ users: [UserSlot: String]) -> String? {
        guard !users.isEmpty else { return nil }
        let mask = users.keys.reduce(1) { $0 | 1 << ($1.rawValue - 1) }
        let names = users.sorted { $0.key < $1.key }.map { "name \($0.key.rawValue) \($0.value)\n" }
        return String(format: "nxnative-users-2 %02x\n", mask) + names.joined()
    }

    static func names(of save: URL) -> [Int: String] {
        guard let text = try? String(contentsOfFile: save.path + ".users", encoding: .utf8) else { return [:] }
        var names: [Int: String] = [:]
        for line in text.split(separator: "\n") where line.hasPrefix("name ") {
            let parts = line.dropFirst(5).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let slot = Int(parts[0]) else { continue }
            names[slot] = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return names
    }

    static func write(_ users: [UserSlot: String], save: URL) throws(Reason) {
        guard let text = text(users) else { return }
        let file = URL(fileURLWithPath: save.path + ".users")
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }
}
