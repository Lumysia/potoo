import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

struct S2ArmHome: GameAppHome {
    private static let refused = "savedata-problem"
    private static let imported = "savedata-"
    private static let ended = "优雅退出完成"
    private static let stuck = "服务层关停：GPU 卡住"
    private static let stuckStatus: Int32 = 86

    let title: URL
    let name = ""
    let firstFrame = "nnMain → 首帧上屏"
    let quitsWhenAsked = false
    let keepsSavesWhole = true

    var url: URL { title.appendingPathComponent("home", isDirectory: true) }
    var console: URL { title.appendingPathComponent("console", isDirectory: true) }
    var storage: URL { console.appendingPathComponent("bis", isDirectory: true) }
    var saves: URL { title.appendingPathComponent("saves", isDirectory: true) }
    var previous: URL { title.appendingPathComponent("previous", isDirectory: true) }
    var documents: URL { title.appendingPathComponent("documents", isDirectory: true) }
    var snapshots: URL { title.appendingPathComponent("snapshots", isDirectory: true) }
    var cheats: URL { title.appendingPathComponent("cheats", isDirectory: true) }
    var mods: URL { title.appendingPathComponent("mods", isDirectory: true) }
    var cache: URL { title.appendingPathComponent("cache", isDirectory: true) }
    var log: URL { title.appendingPathComponent("game.log") }
    var logs: [URL] { [log] }

    /// This engine shows a game the first half of the id first, and nxnative the second. A game keeps
    /// the id in its save, so the halves are swapped for it to meet the same user in both.
    static func user(_ id: String) -> String { String(id.suffix(16) + id.prefix(16)) }

    static func folder(of id: String) -> String { "SaveData-\(user(id))" }

    func prepare() throws(Reason) {
        let manager = FileManager.default
        do {
            if manager.fileExists(atPath: storage.path) {
                if manager.fileExists(atPath: previous.path) { try manager.removeItem(at: previous) }
                try manager.createDirectory(at: previous, withIntermediateDirectories: true)
                try manager.moveItem(at: storage, to: previous.appendingPathComponent(storage.lastPathComponent, isDirectory: true))
            }
            for old in [saves, log, console.appendingPathComponent("system/Profiles.json")] + records() where manager.fileExists(atPath: old.path) {
                try manager.removeItem(at: old)
            }
            for folder in [url, console, saves, documents, snapshots, cheats, mods] + ["shaders", "pso", "macros"].map({ cache.appendingPathComponent($0, isDirectory: true) }) {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        } catch {
            throw Reason(error)
        }
    }

    private func records() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: console, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix(Self.imported) }
    }

    func refusedSave() -> String? {
        records().map(\.lastPathComponent).first { $0.hasPrefix(Self.refused) }
    }

    func live(_ save: PlayedSave) -> URL? {
        let user = save.folder.split(separator: "/").first.map { String($0.dropFirst(Self.folder(of: "").count)) } ?? ""
        let owner = save.part == .device ? ConsoleSave.device : ConsoleSave.player(Self.user(user))
        let all = storage.appendingPathComponent("user/save", isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: all.path)) ?? []).sorted()
        return names.lazy.map { all.appendingPathComponent($0, isDirectory: true) }.first { ConsoleSave(in: $0) == owner }?.appendingPathComponent("0", isDirectory: true)
    }

    /// The engine keeps no record of its games' ends, but the last line of an orderly one is always the same.
    func exit(of pid: Int32) -> ExitRecord? {
        guard let text = try? Data(contentsOf: log), text.range(of: Data(Self.ended.utf8)) != nil else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: log.path)[.modificationDate] as? Date) ?? Date()
        return ExitRecord(kind: .exited, status: text.range(of: Data(Self.stuck.utf8)) == nil ? 0 : Self.stuckStatus, at: at)
    }
}

struct ConsoleSave: Hashable {
    private static let user = 0x08..<0x18
    private static let kind = 0x20
    private static let playerKind: UInt8 = 1
    private static let deviceKind: UInt8 = 3

    let kind: UInt8
    let user: Data

    static let device = ConsoleSave(kind: deviceKind, user: Data(count: user.count))

    static func player(_ id: String) -> ConsoleSave { ConsoleSave(kind: playerKind, user: GamePlayer.bytes(of: id)) }

    private init(kind: UInt8, user: Data) {
        self.kind = kind
        self.user = user
    }

    init?(in folder: URL) {
        guard let record = try? Data(contentsOf: folder.appendingPathComponent("ExtraData0")), record.count > Self.kind else { return nil }
        self.init(kind: record[Self.kind], user: record[Self.user])
    }
}
