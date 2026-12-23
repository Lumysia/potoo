import Foundation
import PotooInterface

/// A room lives only while its host's app runs, so an offline host has no room, whatever the
/// message says.
public enum InviteStanding: Hashable, Sendable {
    case open(players: Int, capacity: Int)
    case over(Reason)
    case unreachable

    public init(_ invite: RoomInvite, hostIsOnline: Bool, tried: Reason? = nil, now: Date = .now) {
        switch invite.state {
        case .closed:
            self = .over(.roomClosed)
        case .full:
            self = .over(.roomFull)
        case .open(let players, let capacity):
            if invite.expires <= now {
                self = .over(.inviteExpired)
            } else if !hostIsOnline {
                self = .over(.roomClosed)
            } else if tried?.code == Reason.roomUnreachable.code {
                self = .unreachable
            } else if let tried {
                self = .over(tried)
            } else {
                self = .open(players: players, capacity: capacity)
            }
        }
    }
}
