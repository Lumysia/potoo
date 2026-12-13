import Foundation
struct SessionLine: Decodable, Equatable, Sendable {
    enum Event: String, Sendable {
        case start
        case frame
        case commit
        case snapshot
        case end
    }

    var event: Event?
    var time: Date
    var pid: Int32
    var titleID: String?
    var outcome: String?
    var signal: Int32?
    var exitCode: Int32?
    var user: Int?
    var commitNumber: Int?
    var hash: String?
    var snapshot: String?

    private enum CodingKeys: String, CodingKey {
        case ev, t, pid, outcome, sig, user, n, hash
        case snapshot = "dir"
        case titleID = "title_id"
        case exitCode = "exit_code"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        event = Event(rawValue: try container.decode(String.self, forKey: .ev))
        time = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .t))
        pid = try container.decode(Int32.self, forKey: .pid)
        titleID = try container.decodeIfPresent(String.self, forKey: .titleID)
        outcome = try container.decodeIfPresent(String.self, forKey: .outcome)
        signal = try container.decodeIfPresent(Int32.self, forKey: .sig)
        exitCode = try container.decodeIfPresent(Int32.self, forKey: .exitCode)
        user = try container.decodeIfPresent(Int.self, forKey: .user)
        commitNumber = try container.decodeIfPresent(Int.self, forKey: .n)
        hash = try container.decodeIfPresent(String.self, forKey: .hash)
        snapshot = try container.decodeIfPresent(String.self, forKey: .snapshot)
    }

    init(event: Event?, time: Date, pid: Int32 = 1, outcome: String? = nil, signal: Int32? = nil, exitCode: Int32? = nil, user: Int? = nil, commitNumber: Int? = nil, hash: String? = nil, snapshot: String? = nil) {
        self.event = event
        self.time = time
        self.pid = pid
        self.outcome = outcome
        self.signal = signal
        self.exitCode = exitCode
        self.user = user
        self.commitNumber = commitNumber
        self.hash = hash
        self.snapshot = snapshot
    }
    static func complete(in data: Data) -> (lines: [SessionLine], consumed: Int) {
        guard let last = data.lastIndex(of: UInt8(ascii: "\n")) else { return ([], 0) }
        let decoder = JSONDecoder()
        let lines = data[data.startIndex..<last].split(separator: UInt8(ascii: "\n")).compactMap { line -> SessionLine? in
            guard let schema = try? decoder.decode(Schema.self, from: line), schema.schema == 1 else { return nil }
            return try? decoder.decode(SessionLine.self, from: line)
        }
        return (lines, data.distance(from: data.startIndex, to: last) + 1)
    }

    private struct Schema: Decodable {
        var schema: Int
    }
}
