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
