import Foundation

/// One line of the NSP script's `--progress json` stream (nxnative docs/frontends.md).
struct ProgressEvent: Decodable, Equatable {
    var ev: String
    var k: Int?
    var n: Int?
    var name: String?
    var done: Double?
    var total: Double?
    var ok: Bool?
    var warn: Bool?
    var summary: String?
    var elapsed: Double?
    var msg: String?
    var version: String?
    var reason: String?

    private enum CodingKeys: String, CodingKey {
        case ev, k, n, name, done, total, ok, warn, summary, elapsed, msg, version, reason
    }

    static func parse(_ line: String) -> ProgressEvent? {
        guard line.first == "{" else { return nil }
        return try? JSONDecoder().decode(ProgressEvent.self, from: Data(line.utf8))
    }

    var isError: Bool {
        ev == "say" && (msg?.hasPrefix("[RED] ") ?? false)
    }
}
