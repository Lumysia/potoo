import Foundation
import PotooInterface

struct SaveReportLine: Sendable {
    let fields: [String: String]

    init(_ line: String) {
        fields = Dictionary(line.split(separator: " ").compactMap { pair -> (String, String)? in
            let parts = pair.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        }) { $1 }
    }

    func report(pending: PendingSave? = nil) throws(Reason) -> SaveReport {
        guard fields["cloud"] != "-1" else { throw Reason.cloudUnavailable }
        let local = pending.map(\.version) ?? version(fields["local"], saved: fields["saved"])
        return SaveReport(local: local, cloud: version(fields["chash"], saved: fields["csaved"]))
    }

    static func bundle(of title: TitleID, slot: UserSlot, in cloudFolder: URL) -> URL {
        let game = cloudFolder.lastPathComponent == title.rawValue ? cloudFolder : cloudFolder.appendingPathComponent(title.rawValue, isDirectory: true)
        return game.appendingPathComponent(slot == .primary ? "save.dmsync" : "save_user\(slot.rawValue).dmsync")
    }

    private func version(_ hash: String?, saved: String?) -> SaveVersion? {
        guard let hash, hash != "-", let saved = saved.flatMap(TimeInterval.init) else { return nil }
        return SaveVersion(digest: Digest(hash), modified: Date(timeIntervalSince1970: saved))
    }
}

struct PendingSave: Equatable, Sendable {
    var version: SaveVersion?

    static func read(beside save: URL) -> PendingSave? {
        let file = URL(fileURLWithPath: save.path + ".pending")
        guard let text = try? String(contentsOf: file, encoding: .utf8), let line = text.split(separator: "\n").first else { return nil }
        let hash = line.trimmingCharacters(in: .whitespaces)
        guard hash != "none" else { return PendingSave(version: nil) }
        guard hash.count == 32, hash.allSatisfy(\.isHexDigit) else { return nil }
        let started = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date()
        return PendingSave(version: SaveVersion(digest: Digest(hash), modified: started))
    }
}
