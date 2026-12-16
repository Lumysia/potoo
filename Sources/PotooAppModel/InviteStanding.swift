import Foundation
import PotooInterface

/// What an invitation in a chat still offers the person reading it. The message says how the
/// room was when its host last wrote. A room lives only while its host's app runs, so a host who
/// is no longer online has no room, whatever the message says; and what this device found when
/// it tried the room counts for more than the message too.
public enum InviteStanding: Hashable, Sendable {
    case open(players: Int, capacity: Int)
    /// Nothing to join anymore: the room closed or filled, or the invitation ran out.
    case over(Reason)
    /// The room gave no answer when this device tried it. Trying again is all there is to do.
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
