import BurrowCore
import PotooBurrow
import PotooInterface

public enum PostAudience: Hashable, Sendable {
    case allFriends
    case allExcept(Set<PersonID>)
    case only(Set<PersonID>)
    case group(GroupID)

    public var hasReaders: Bool { self != .only([]) }

    var isLimited: Bool {
        switch self {
        case .allFriends, .group: false
        case .allExcept, .only: true
        }
    }

    var note: PostReach? {
        switch self {
        case .allFriends: PostReach(isForEveryone: true)
        case .allExcept(let people): PostReach(isForEveryone: true, except: people.sorted().map(PersonRef.init))
        case .only: PostReach(isForEveryone: false)
        case .group: nil
        }
    }

    func readers(among friends: Set<PersonID>) -> MomentAudience {
        switch self {
        case .allFriends: .friends(friends)
        case .allExcept(let people): .friends(friends.subtracting(people))
        case .only(let people): .friends(people.intersection(friends))
        case .group(let group): .group(group)
        }
    }
}

extension Moment {
    var reach: PostReach? {
        guard let note = authorNote, note.kind.rawValue == PostReach.descriptor.name else { return nil }
        return try? PostReach.decoded(from: note.bytes, version: note.version)
    }

    func isMeant(for friend: PersonID) -> Bool {
        if awaitsAuthorNote { return false }
        if authorNote == nil { return true }
        guard let reach else { return false }
        return reach.isForEveryone && !reach.except.contains(PersonRef(friend))
    }
}

extension AppPayload {
    init(_ value: some PotooInterface.DataKind) throws(Reason) {
        let descriptor = type(of: value).descriptor
        self.init(kind: KindName(descriptor.name), version: descriptor.version, bytes: try value.encoded())
    }
}
