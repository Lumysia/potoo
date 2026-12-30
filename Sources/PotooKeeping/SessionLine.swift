import Foundation
package struct SessionLine: Codable, Equatable, Sendable {
    package enum Event: String, Sendable {
        case start
        case frame
        case commit
        case snapshot
        case end
        case codePlugin = "code_plugin"
    }

    /// The outcome of a game that didn't start because a mod isn't made for it.
    package static let modRefused = "mod_refused"

    package var event: Event?
    package var time: Date
    package var pid: Int32
    package var titleID: String?
    package var outcome: String?
    package var signal: Int32?
    package var exitCode: Int32?
    package var user: Int?
    package var commitNumber: Int?
    package var hash: String?
    package var snapshot: String?
    package var name: String?
    package var state: String?

    private enum CodingKeys: String, CodingKey {
        case schema, ev, t, pid, outcome, sig, user, n, hash, name, state
        case snapshot = "dir"
        case titleID = "title_id"
        case exitCode = "exit_code"
    }

    package init(from decoder: any Decoder) throws {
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
        name = try container.decodeIfPresent(String.self, forKey: .name)
        state = try container.decodeIfPresent(String.self, forKey: .state)
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schema, forKey: .schema)
        try container.encode(event?.rawValue, forKey: .ev)
        try container.encode(time.timeIntervalSince1970, forKey: .t)
        try container.encode(pid, forKey: .pid)
        try container.encodeIfPresent(titleID, forKey: .titleID)
        try container.encodeIfPresent(outcome, forKey: .outcome)
        try container.encodeIfPresent(signal, forKey: .sig)
        try container.encodeIfPresent(exitCode, forKey: .exitCode)
        try container.encodeIfPresent(user, forKey: .user)
        try container.encodeIfPresent(commitNumber, forKey: .n)
        try container.encodeIfPresent(hash, forKey: .hash)
        try container.encodeIfPresent(snapshot, forKey: .snapshot)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(state, forKey: .state)
    }

    package init(event: Event?, time: Date, pid: Int32 = 1, outcome: String? = nil, signal: Int32? = nil, exitCode: Int32? = nil, user: Int? = nil, commitNumber: Int? = nil, hash: String? = nil, snapshot: String? = nil) {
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

    private static let schema = 1

    package static func complete(in data: Data) -> (lines: [SessionLine], consumed: Int) {
        guard let last = data.lastIndex(of: UInt8(ascii: "\n")) else { return ([], 0) }
        let decoder = JSONDecoder()
        let lines = data[data.startIndex..<last].split(separator: UInt8(ascii: "\n")).compactMap { line -> SessionLine? in
            guard let schema = try? decoder.decode(Schema.self, from: line), schema.schema == Self.schema else { return nil }
            return try? decoder.decode(SessionLine.self, from: line)
        }
        return (lines, data.distance(from: data.startIndex, to: last) + 1)
    }

    private struct Schema: Decodable {
        var schema: Int
    }
}
