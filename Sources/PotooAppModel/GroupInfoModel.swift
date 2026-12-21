import Foundation
import Observation
import PotooBurrow
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.ChatGroup
import struct BurrowCore.FileLocation
import typealias BurrowCore.GroupID
import enum BurrowCore.GroupRole
import enum BurrowCore.Limits
import struct BurrowCore.Person
import enum BurrowCore.PersonName
import typealias BurrowCore.PersonID
import enum BurrowCore.Scope

/// One group's page: its name and photo, who is in it with which role, and what the player may
/// change about it. It reads the group from Burrow's directory, so every change shows at once.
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

    /// The group while the player is in it.
    public var group: ChatGroup? {
        burrow.friends.directory.groups[id].flatMap { $0.myRole == nil ? nil : $0 }
    }

    public var permissions: GroupPermissions {
        GroupPermissions(myRole: group?.myRole, memberCount: group?.members.count ?? 0)
    }

    /// The player first, then by role and name.
    public var members: [GroupMemberRow] {
        guard let group else { return [] }
        let directory = burrow.friends.directory
        return group.members.map { member in
            GroupMemberRow(person: member.person, name: directory.name(of: member.person), role: member.role, isMe: member.person == directory.me, known: directory.person(member.person))
        }
        .sorted(by: GroupMemberRow.listOrder)
    }

    /// Friends who aren't in the group yet: whom the player can add.
    public var candidates: [Person] {
        let inGroup = Set(group?.members.map(\.person) ?? [])
        return friends.groupCandidates.filter { !inGroup.contains($0.id) }
    }

    /// Whether the group would have no admin once the player leaves it.
    public var isOnlyAdmin: Bool {
        guard let group, group.myRole == .admin else { return false }
        return group.members.filter { $0.role == .admin }.count == 1 && group.members.count > 1
    }

    public func rename(to name: String) async -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        guard name != group?.name else { return true }
        return await perform { () async throws(BurrowError) in try await self.burrow.groups.rename(self.id, to: name) } != nil
    }

    /// Cuts a picked image down to a photo, or nil when it can't be read.
    public func photo(from image: Data) async -> PlayerPhoto? {
        await pictures.keep(image)
    }

    /// Makes the photo the group's picture, which every member's devices can fetch.
    public func setPhoto(_ photo: PlayerPhoto) async {
        await perform { () async throws(BurrowError) in
            let file = try await self.burrow.files.add(.inPlace(FileLocation(root: AppFolder.pictures.rawValue, path: photo.fileName)), readers: .messageReaders)
            try await self.burrow.groups.setAvatar(file, of: self.id)
        }
    }

    public func removePhoto() async {
        await perform { () async throws(BurrowError) in try await self.burrow.groups.setAvatar(nil, of: self.id) }
    }

    /// Adds friends as members, one at a time, and stops at the first that fails.
    public func add(_ people: Set<PersonID>) async -> Bool {
        for person in people.sorted() {
            guard await perform({ () async throws(BurrowError) in try await self.burrow.groups.add(person, as: GroupPermissions.newMemberRole, to: self.id) }) != nil else { return false }
        }
        return true
    }

    public func setRole(_ role: GroupRole, of person: PersonID) async {
        guard group?.members.first(where: { $0.person == person })?.role != role else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.groups.setRole(role, of: person, in: self.id) }
    }

    public func remove(_ person: PersonID) async {
        await perform { () async throws(BurrowError) in try await self.burrow.groups.remove(person, from: self.id) }
    }

    @discardableResult
    private func perform<T>(function: String = #function, _ action: () async throws(BurrowError) -> T) async -> T? {
        switch await outcome(function: function, action) {
        case .success(let value): return value
        case .failure(let error):
            friends.failure = error
            return nil
        }
    }
}

/// What a role lets the player do in a group, as Burrow enforces it: admins change everything,
/// members who can add people add friends as members, and everyone may leave.
public struct GroupPermissions: Hashable, Sendable {
    /// The role a new member gets, the highest one a member who can add people may give.
    public static let newMemberRole = GroupRole.member

    public let myRole: GroupRole?
    public let memberCount: Int

    public init(myRole: GroupRole?, memberCount: Int) {
        self.myRole = myRole
        self.memberCount = memberCount
    }

    /// Changing the name and the photo.
    public var canEdit: Bool { myRole == .admin }
    public var canAdd: Bool { (myRole ?? .reader) >= .inviter && memberCount < Limits.groupMembers }

    /// Giving other members a role and taking them out; the player's own way out is Leave.
    public func canManage(_ member: GroupMemberRow) -> Bool {
        myRole == .admin && !member.isMe
    }
}

public struct GroupMemberRow: Identifiable, Hashable, Sendable {
    public let person: PersonID
    public let name: PersonName
    public let role: GroupRole
    public let isMe: Bool
    /// The person as the directory knows them, for their picture and page.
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
