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

    func report() throws(Reason) -> SaveReport {
        guard fields["cloud"] != "-1" else { throw Reason.cloudUnavailable }
        return SaveReport(local: version(fields["local"], saved: fields["saved"]), cloud: version(fields["chash"], saved: fields["csaved"]))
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
