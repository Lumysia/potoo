import BurrowCore
import Foundation
import PotooInterface

/// Kept in a file: a room ends with the app that hosts it, and the host's next start closes the
/// invitations it left open.
struct SentInvites: Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var message: MessageID
        var invite: RoomInvite
    }

    private let file: StoredFile<[Entry]>

    init(file: URL) {
        self.file = StoredFile(file)
    }

    func read() throws(Reason) -> [Entry] {
        try file.read() ?? []
    }

    func add(_ entry: Entry) throws(Reason) {
        try write(read().filter { $0.message != entry.message } + [entry])
    }

    func remove(_ messages: Set<MessageID>) throws(Reason) {
        guard !messages.isEmpty else { return }
        try write(read().filter { !messages.contains($0.message) })
    }

    private func write(_ entries: [Entry]) throws(Reason) {
        guard entries.isEmpty else { return try file.write(entries) }
        do {
            try FileManager.default.removeItem(at: file.url)
        } catch CocoaError.fileNoSuchFile {
        } catch {
            throw Reason(error)
        }
    }
}
