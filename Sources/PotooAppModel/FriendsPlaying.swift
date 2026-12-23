import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class FriendsPlaying {
    private static let log = Log("playing")
    private static let kind = StatusKind<PlayingStatus>(PlayingStatus.self)

    public private(set) var statuses: [PersonID: PlayingStatus] = [:]

    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var seen: Set<PersonID> = []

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

    public func playing(_ person: PersonID) -> PlayingStatus? {
        statuses[person]
    }

    nonisolated static func latest(_ entries: [StatusEntry<PlayingStatus>], besides me: PersonID) -> [PersonID: PlayingStatus] {
        var latest: [PersonID: PlayingStatus] = [:]
        for entry in entries where entry.peer.person != me {
            if let known = latest[entry.peer.person], known.since >= entry.value.since { continue }
            latest[entry.peer.person] = entry.value
        }
        return latest
    }

    private func take(_ latest: [PersonID: PlayingStatus]) {
        let arrived = Set(latest.keys).subtracting(seen)
        for person in arrived {
            guard let status = latest[person] else { continue }
            Self.log.note("seen friend playing title=\(status.title.rawValue) since_s=\(Int(Date().timeIntervalSince(status.since)))")
        }
        seen = Set(latest.keys)
        if latest != statuses { statuses = latest }
    }
}
