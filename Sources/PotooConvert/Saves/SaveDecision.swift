import Foundation

public enum SaveVerdict: String, Codable, Hashable, Sendable {
    case noSave
    case same
    case cloudNewer
    case localNewer
    case localOnly
    case cloudMissing
    case bothChanged
    case cloudUnreadable

    public var needsPersonJudgement: Bool { self == .bothChanged || self == .cloudMissing || self == .cloudUnreadable }
}

enum SaveDecision {
    static func decide(local: String?, base: String?, cloud: String?, cloudReadable: Bool) -> SaveVerdict {
        guard cloudReadable else { return .cloudUnreadable }
        let l = local ?? "", b = base ?? "", c = cloud ?? ""
        if c.isEmpty { return l.isEmpty ? .noSave : (b.isEmpty ? .localOnly : .cloudMissing) }
        if l == c { return .same }
        if l.isEmpty { return .cloudNewer }
        if !b.isEmpty && l == b { return .cloudNewer }
        if !b.isEmpty && c == b { return .localNewer }
        return .bothChanged
    }

    static func baseline(from text: String?) -> String? {
        guard let text else { return nil }
        var found: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == "base", parts[1].count == EngineSaveFormat.hashDigits, parts[1].allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { continue }
            found = String(parts[1])
        }
        return found
    }
}
