import BurrowCore
import Foundation
import PotooInterface

/// The invitations this device sent for rooms it hosts that it hasn't marked closed yet, kept in
/// a file so the list outlives the app. A room ends with the app that hosts it, however the app
/// ended, and the host's next start closes the invitations that room left open.
struct SentInvites: Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var message: MessageID
        var invite: RoomInvite
    }

    let file: URL

    func read() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    func write(_ entries: [Entry]) {
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: file)
        } else if let data = try? JSONEncoder().encode(entries) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    func add(_ entry: Entry) {
        write(read().filter { $0.message != entry.message } + [entry])
    }

    func remove(_ messages: Set<MessageID>) {
        guard !messages.isEmpty else { return }
        write(read().filter { !messages.contains($0.message) })
    }
}
