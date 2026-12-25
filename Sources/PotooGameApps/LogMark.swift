import Foundation

/// Words a game writes to its log once.
struct LogMark {
    private let line: Data
    private var read: [URL: UInt64] = [:]

    init(_ words: String) {
        line = Data(words.utf8)
    }

    mutating func isShown(in logs: [URL]) -> Bool {
        for log in logs {
            guard let file = try? FileHandle(forReadingFrom: log) else { continue }
            defer { try? file.close() }
            let from = read[log] ?? 0
            guard (try? file.seek(toOffset: from)) != nil, let data = try? file.readToEnd() else { continue }
            if data.range(of: line) != nil { return true }
            read[log] = from + UInt64(max(0, data.count - line.count))
        }
        return false
    }
}
