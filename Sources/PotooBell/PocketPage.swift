import BurrowCore
import Foundation
import PotooInterface

/// What the notification extension knows about one player: Burrow's own store stays closed to it.
public struct PocketPage: Codable, Hashable, Sendable {
    public struct Contact: Codable, Hashable, Sendable {
        public var id: PersonID
        public var name: String
        public var picture: String?
        public var isMuted: Bool

        public init(id: PersonID, name: String, picture: String? = nil, isMuted: Bool = false) {
            self.id = id
            self.name = name
            self.picture = picture
            self.isMuted = isMuted
        }
    }

    public struct Group: Codable, Hashable, Sendable {
        public var id: GroupID
        public var name: String
        public var picture: String?
        public var isMuted: Bool
        public var members: Set<PersonID>

        public init(id: GroupID, name: String, picture: String? = nil, isMuted: Bool = false, members: Set<PersonID>) {
            self.id = id
            self.name = name
            self.picture = picture
            self.isMuted = isMuted
            self.members = members
        }
    }

    public var player: PlayerID
    public var name: String
    public var friends: [Contact]
    public var groups: [Group]
    public var off: Set<NoticeKind>
    /// Whether this copy can answer a call, so that one may ring.
    public var takesCalls: Bool

    public init(player: PlayerID, name: String, friends: [Contact], groups: [Group], off: Set<NoticeKind> = [], takesCalls: Bool = false) {
        self.player = player
        self.name = name
        self.friends = friends
        self.groups = groups
        self.off = off
        self.takesCalls = takesCalls
    }

    var pictures: Set<String> { Set(friends.compactMap(\.picture) + groups.compactMap(\.picture)) }
}
