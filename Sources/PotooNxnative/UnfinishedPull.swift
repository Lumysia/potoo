import Foundation
import PotooInterface

/// What the engine writes beside a save while the cloud's comes in, `<save>.pull`: where this
/// device's own save is until that is done. A game's next start puts it back; until then what is
/// in place may be half the cloud's.
struct UnfinishedPull {
    private struct Original {
        var had: Int
        var inode: UInt64
    }

    private static let hadSave = 2
    private static let hadSize = 1

    private var kept: URL?
    private var folder: Original?
    private var size: Original?

    static func isLeft(beside save: URL) -> Bool {
        FileManager.default.fileExists(atPath: save.path + ".pull")
    }

    static func read(beside save: URL) -> UnfinishedPull? {
        guard let text = try? String(contentsOfFile: save.path + ".pull", encoding: .utf8) else { return nil }
        var pull = UnfinishedPull()
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t").map(String.init)
            if fields.count == 2, fields[0] == "kept" { pull.kept = URL(fileURLWithPath: fields[1], isDirectory: true) }
            guard fields.count == 5, fields[1] == "0", let had = Int(fields[2]), let inode = UInt64(fields[4]) else { continue }
            if fields[0] == "folder" { pull.folder = Original(had: had, inode: inode) }
            if fields[0] == "size" { pull.size = Original(had: had, inode: inode) }
        }
        return pull
    }

    /// The pieces of this device's save, wherever the pull left them; nil when it had none.
    func original(of save: URL) throws(Reason) -> [String: URL]? {
        guard let folder else { throw Self.unreadable }
        guard folder.had == Self.hadSave else { return nil }
        guard let found = find(folder, "", of: save) else { throw Self.unreadable }
        guard let size, size.had == Self.hadSize else { return ["": found] }
        guard let record = find(size, ".size", of: save) else { throw Self.unreadable }
        return ["": found, ".size": record]
    }

    static let unreadable = Reason.damagedFile.with(["save": "pull"])

    private func find(_ original: Original, _ suffix: String, of save: URL) -> URL? {
        let places = [SaveCopy.piece(suffix, of: save)] + (kept.map { [SaveCopy.piece(suffix, of: SaveCopy.save(in: $0))] } ?? [])
        return places.first { (try? FileManager.default.attributesOfItem(atPath: $0.path)[.systemFileNumber] as? NSNumber)?.uint64Value == original.inode }
    }
}
