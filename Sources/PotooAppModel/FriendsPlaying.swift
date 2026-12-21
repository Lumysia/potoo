import Foundation
import Observation
import PotooBurrow
import PotooInterface
import class BurrowCore.Burrow
import typealias BurrowCore.PersonID
import struct BurrowCore.StatusEntry
import struct BurrowCore.StatusKind

/// What each friend is playing now: the "playing" status their devices publish through Burrow,
/// read for every friend at once so a friend's row, their page and Activity agree. A status
/// lives a minute without a refresh, so a friend who stopped or went away drops out by itself.
@Observable
public final class FriendsPlaying {
    private static let log = Log("playing")
    private static let kind = StatusKind<PlayingStatus>(PlayingStatus.self)

    public private(set) var statuses: [BurrowCore.PersonID: PlayingStatus] = [:]

    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var seen: Set<BurrowCore.PersonID> = []

    init(burrow: Burrow) {
        let me = burrow.identity.me
        let entries = burrow.data.entries(of: Self.kind)
        following = Task { [weak self] in
            for await list in entries {
                guard let self else { return }
                self.take(Self.latest(list, besides: me))
            }
        }
    }

    deinit {
        following?.cancel()
    }

    public func playing(_ person: BurrowCore.PersonID) -> PlayingStatus? {
        statuses[person]
    }

    /// Each person's newest status from any of their devices, leaving out the player's own.
    nonisolated static func latest(_ entries: [StatusEntry<PlayingStatus>], besides me: BurrowCore.PersonID) -> [BurrowCore.PersonID: PlayingStatus] {
        var latest: [BurrowCore.PersonID: PlayingStatus] = [:]
        for entry in entries where entry.peer.person != me {
            if let known = latest[entry.peer.person], known.since >= entry.value.since { continue }
            latest[entry.peer.person] = entry.value
        }
        return latest
    }

    private func take(_ latest: [BurrowCore.PersonID: PlayingStatus]) {
        let arrived = Set(latest.keys).subtracting(seen)
        for person in arrived {
            guard let status = latest[person] else { continue }
            Self.log.note("seen friend playing title=\(status.title.rawValue) since_s=\(Int(Date().timeIntervalSince(status.since)))")
        }
        seen = Set(latest.keys)
        if latest != statuses { statuses = latest }
    }
}
