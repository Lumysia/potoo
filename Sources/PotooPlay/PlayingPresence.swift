import struct BurrowCore.AppData
import struct BurrowCore.PeerDevice
import struct BurrowCore.StatusEntry
import struct BurrowCore.StatusKind
import Foundation
import PotooBurrow
import PotooInterface

/// The "playing" status this device publishes while a game runs, and what the person's other
/// devices publish. Without Burrow nothing is published and nothing is seen.
actor PlayingPresence {
    private static let log = Log("playing")

    private let kind = StatusKind<PlayingStatus>(PlayingStatus.self)
    private var me: PeerDevice?
    private var others: [StatusEntry<PlayingStatus>] = []
    private var watcher: Task<Void, Never>?
    private var shown: KeptStatus<PlayingStatus>?
    private var current: PlayingStatus?

    func connect(_ data: AppData, as me: PeerDevice) async {
        self.me = me
        watcher?.cancel()
        let kind = kind
        watcher = Task { [weak self] in
            for await entries in data.entries(of: kind) {
                await self?.seen(entries)
            }
        }
        shown = KeptStatus(kind, in: data)
        await publish(current)
    }

    func disconnect() {
        watcher?.cancel()
        watcher = nil
        shown = nil
        others = []
    }

    /// Publishes `status`, or withdraws it with nil, and keeps it fresh until changed.
    func publish(_ status: PlayingStatus?) async {
        current = status
        guard let shown, await shown.show(status) else { return }
        Self.log.note("playing \(status.map { "published title=\($0.title.rawValue)" } ?? "withdrawn")")
    }

    /// Whether another device of this person reports playing `title`.
    func playingElsewhere(_ title: TitleID) -> Bool {
        guard let me else { return false }
        return others.contains { $0.peer.person == me.person && $0.peer.device != me.device && $0.value.title == title }
    }

    private func seen(_ entries: [StatusEntry<PlayingStatus>]) {
        others = entries
    }
}
