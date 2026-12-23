import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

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

    func publish(_ status: PlayingStatus?) async {
        current = status
        guard let shown, await shown.show(status) else { return }
        Self.log.note("playing \(status.map { "published title=\($0.title.rawValue)" } ?? "withdrawn")")
    }

    func playingElsewhere(_ title: TitleID) -> Bool {
        guard let me else { return false }
        return others.contains { $0.peer.person == me.person && $0.peer.device != me.device && $0.value.title == title }
    }

    private func seen(_ entries: [StatusEntry<PlayingStatus>]) {
        others = entries
    }
}
