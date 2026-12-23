import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class GroupInfoModel {
    public let id: GroupID
    public let friends: FriendsModel
    private let pictures: Pictures

    public init(id: GroupID, friends: FriendsModel, pictures: Pictures) {
        self.id = id
        self.friends = friends
        self.pictures = pictures
    }

    public var burrow: Burrow { friends.burrow }
    public var scope: Scope { .group(id) }

    public var group: ChatGroup? {
        burrow.friends.directory.groups[id].flatMap { $0.myRole == nil ? nil : $0 }
    }

    public var permissions: GroupPermissions {
        GroupPermissions(myRole: group?.myRole, memberCount: group?.members.count ?? 0)
    }

    public var members: [GroupMemberRow] {
        guard let group else { return [] }
        let directory = burrow.friends.directory
        return group.members.map { member in
            GroupMemberRow(person: member.person, name: directory.name(of: member.person), role: member.role, isMe: member.person == directory.me, known: directory.person(member.person))
        }
        .sorted(by: GroupMemberRow.listOrder)
    }

    public var candidates: [Person] {
        let inGroup = Set(group?.members.map(\.person) ?? [])
        return friends.groupCandidates.filter { !inGroup.contains($0.id) }
    }

    public var isOnlyAdmin: Bool {
        guard let group, group.myRole == .admin else { return false }
        return group.members.filter { $0.role == .admin }.count == 1 && group.members.count > 1
    }

    public func rename(to name: String) async -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        guard name != group?.name else { return true }
        return await friends.perform { () async throws(BurrowError) in try await self.burrow.groups.rename(self.id, to: name) } != nil
    }

    public func photo(from image: Data) async -> PlayerPhoto? {
        await pictures.keep(image)
    }

    public func setPhoto(_ photo: PlayerPhoto) async {
        await friends.perform { () async throws(BurrowError) in
            let file = try await self.burrow.files.add(.inPlace(FileLocation(root: AppFolder.pictures.rawValue, path: photo.fileName)), readers: .messageReaders)
            try await self.burrow.groups.setAvatar(file, of: self.id)
        }
    }

    public func removePhoto() async {
        await friends.perform { () async throws(BurrowError) in try await self.burrow.groups.setAvatar(nil, of: self.id) }
    }

    public func add(_ people: Set<PersonID>) async -> Bool {
        for person in people.sorted() {
            guard await friends.perform({ () async throws(BurrowError) in try await self.burrow.groups.add(person, as: GroupPermissions.newMemberRole, to: self.id) }) != nil else { return false }
        }
        return true
    }

    public func setRole(_ role: GroupRole, of person: PersonID) async {
        guard group?.members.first(where: { $0.person == person })?.role != role else { return }
        await friends.perform { () async throws(BurrowError) in try await self.burrow.groups.setRole(role, of: person, in: self.id) }
    }

    public func remove(_ person: PersonID) async {
        await friends.perform { () async throws(BurrowError) in try await self.burrow.groups.remove(person, from: self.id) }
    }
}

public struct GroupPermissions: Hashable, Sendable {
    public static let newMemberRole = GroupRole.member

    public let myRole: GroupRole?
    public let memberCount: Int

    public init(myRole: GroupRole?, memberCount: Int) {
        self.myRole = myRole
        self.memberCount = memberCount
    }

    public var canEdit: Bool { myRole == .admin }
    public var canAdd: Bool { (myRole ?? .reader) >= .inviter && memberCount < Limits.groupMembers }

    public func canManage(_ member: GroupMemberRow) -> Bool {
        myRole == .admin && !member.isMe
    }
}

public struct GroupMemberRow: Identifiable, Hashable, Sendable {
    public let person: PersonID
    public let name: PersonName
    public let role: GroupRole
    public let isMe: Bool
    public let known: Person?

    public var id: PersonID { person }

    static func listOrder(_ lhs: GroupMemberRow, _ rhs: GroupMemberRow) -> Bool {
        if lhs.isMe != rhs.isMe { return lhs.isMe }
        if lhs.role != rhs.role { return lhs.role > rhs.role }
        return lhs.sortName.localizedStandardCompare(rhs.sortName) == .orderedAscending
    }

    private var sortName: String {
        switch name {
        case .me: ""
        case .friend(let name), .known(let name): name
        case .stranger(let shortCode): shortCode
        }
    }
}
