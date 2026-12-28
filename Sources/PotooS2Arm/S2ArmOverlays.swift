import Foundation
import PotooConsole
import PotooInterface

extension S2ArmHome {
    private static let turnedOn = "enabled.txt"
    private static let status = "status.txt"

    /// The engine lays the folders over the game in the order of their names, the last winning, and follows no links.
    func lay(mods folders: [URL]) throws(Reason) {
        let manager = FileManager.default
        do {
            if manager.fileExists(atPath: mods.path) { try manager.removeItem(at: mods) }
            try manager.createDirectory(at: mods, withIntermediateDirectories: true)
            for (index, folder) in folders.reversed().enumerated() {
                let mod = mods.appendingPathComponent(String(format: "%04d", index), isDirectory: true)
                try manager.createDirectory(at: mod, withIntermediateDirectories: true)
                try manager.copyItem(at: folder.resolvingSymlinksInPath(), to: mod.appendingPathComponent("romfs", isDirectory: true))
            }
        } catch {
            throw Reason(error)
        }
    }

    /// The engine reads a file again whenever it was written, so one that says the same is left alone.
    func lay(cheats folder: URL?, of build: GameBuildID) throws(Reason) {
        var files: [(name: String, text: String)] = []
        if let folder {
            let handed = HandedCheats(in: folder, of: build), cheats = "\(handed.build).txt"
            func name(_ cheat: HandedCheats.Cheat) -> String { cheat.name.trimmingCharacters(in: .whitespaces) }
            if !handed.cheats.isEmpty {
                files.append((cheats, handed.cheats.map { cheat in
                    ([cheat.isAlways ? "{\(name(cheat))}" : "[\(name(cheat))]"] + cheat.code).map { $0 + "\n" }.joined()
                }.joined()))
                files.append((Self.turnedOn, handed.cheats.filter(\.isOn).map { "\(cheats)/\(name($0))\n" }.joined()))
            }
        }
        let manager = FileManager.default
        do {
            for old in (try? manager.contentsOfDirectory(atPath: cheats.path)) ?? [] where old != Self.status && !files.contains(where: { $0.name == old }) {
                try manager.removeItem(at: cheats.appendingPathComponent(old))
            }
            for (name, text) in files {
                let file = cheats.appendingPathComponent(name), data = Data(text.utf8)
                if (try? Data(contentsOf: file)) != data { try data.write(to: file, options: .atomic) }
            }
        } catch {
            throw Reason(error)
        }
    }
}
