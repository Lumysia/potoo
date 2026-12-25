import Foundation
import PotooNxnative

enum ExitLedger {
    static func exit(of pid: Int32, in file: URL) -> ExitRecord? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let line = text.split(separator: "\n").last(where: { $0.contains("[\(pid)] [exit] ") }),
              let code = line.firstMatch(of: /\(code (-?\d+)\)/).flatMap({ Int32($0.1) }) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date()
        return ExitRecord(kind: .exited, status: code, at: at)
    }
}
