import Foundation
import PotooNxnative

struct FirstFrame {
    private static let line = Data("first presented frame".utf8)
    private var read: [URL: UInt64] = [:]

    mutating func isShown(in logs: [URL]) -> Bool {
        for log in logs {
            guard let file = try? FileHandle(forReadingFrom: log) else { continue }
            defer { try? file.close() }
            let from = read[log] ?? 0
            guard (try? file.seek(toOffset: from)) != nil, let data = try? file.readToEnd() else { continue }
            if data.range(of: Self.line) != nil { return true }
            read[log] = from + UInt64(max(0, data.count - Self.line.count))
        }
        return false
    }
}

enum ExitLedger {
    static func exit(of pid: Int32, in file: URL) -> ExitRecord? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let line = text.split(separator: "\n").last(where: { $0.contains("[\(pid)] [exit] ") }),
              let code = line.firstMatch(of: /\(code (-?\d+)\)/).flatMap({ Int32($0.1) }) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date()
        return ExitRecord(kind: .exited, status: code, at: at)
    }
}
