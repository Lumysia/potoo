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

    func report(pending: PendingSave? = nil, agreed: Digest? = nil) throws(Reason) -> SaveReport {
        guard fields["cloud"] != "-1" else { throw Reason.cloudUnavailable }
        let local = pending.map(\.version) ?? version(fields["local"], saved: fields["saved"])
        return SaveReport(local: local, cloud: version(fields["chash"], saved: fields["csaved"]), agreed: agreed)
    }

    private func version(_ hash: String?, saved: String?) -> SaveVersion? {
        guard let hash, hash != "-", let saved = saved.flatMap(TimeInterval.init) else { return nil }
        return SaveVersion(digest: Digest(hash), modified: Date(timeIntervalSince1970: saved))
    }
}

/// The engine's note beside a save of the version it last had in common with a cloud file.
enum AgreedSave {
    static func read(beside save: URL, with file: String) -> Digest? {
        guard let base = fields(beside: save, with: file)?["base"], base.count == 32, base.allSatisfy(\.isHexDigit) else { return nil }
        return Digest(base)
    }

    /// The damaged cloud file a session may replace.
    static func damage(beside save: URL, with file: String) -> Digest? {
        fields(beside: save, with: file)?["damage"].map { Digest($0) }
    }

    /// Whether the note names a file in another folder than `file`. It is called the same in every place a player's saves sync with.
    static func isElsewhere(beside save: URL, than file: URL) -> Bool {
        guard let noted = fields(beside: save, with: file.lastPathComponent)?["cloud"]?.removingPercentEncoding else { return false }
        func folder(of file: URL) -> String { file.deletingLastPathComponent().resolvingSymlinksInPath().path }
        return folder(of: URL(fileURLWithPath: noted)) != folder(of: file)
    }

    private static func fields(beside save: URL, with file: String) -> [Substring: String]? {
        guard let text = try? String(contentsOf: SaveCopy.piece(".sync", of: save), encoding: .utf8) else { return nil }
        var fields: [Substring: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            guard fields.updateValue(String(parts[1]), forKey: parts[0]) == nil else { return nil }
        }
        return fields["file"] == file ? fields : nil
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
