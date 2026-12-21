import struct BurrowCore.AppData
import struct BurrowCore.PeerDevice
import struct BurrowCore.StatusEntry
import struct BurrowCore.StatusKind
import Foundation
import PotooBurrow
import PotooInterface

/// The "playing" status this device publishes, kept alive while a game runs, and what the
/// person's other devices publish. Without Burrow nothing is published and nothing is seen.
actor PlayingPresence {
    static let refresh: Duration = .seconds(25)
    private static let log = Log("playing")

    private let kind = StatusKind<PlayingStatus>(PlayingStatus.self)
    private var data: AppData?
    private var me: PeerDevice?
    private var others: [StatusEntry<PlayingStatus>] = []
    private var watcher: Task<Void, Never>?
    private var keeper: Task<Void, Never>?
    private var current: PlayingStatus?

    func attach(_ data: AppData, as me: PeerDevice) async {
        self.data = data
        self.me = me
        watcher?.cancel()
        let kind = kind
        watcher = Task { [weak self] in
            for await entries in data.entries(of: kind) {
                await self?.seen(entries)
            }
        }
        if let current { await publish(current) }
    }

    /// Publishes `status`, or withdraws it with nil, and keeps it fresh until changed.
    func publish(_ status: PlayingStatus?) async {
        current = status
        keeper?.cancel()
        guard let data else { return }
        let kind = kind
        do {
            try await data.publish(status, as: kind)
            Self.log.note("playing \(status.map { "published title=\($0.title.rawValue)" } ?? "withdrawn")")
        } catch {
            Self.log.problem("playing publish failed error=\(error)")
        }
        guard status != nil else { return }
        keeper = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.refresh)
                guard !Task.isCancelled, let status = await self?.current else { return }
                try? await data.publish(status, as: kind)
            }
        }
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
