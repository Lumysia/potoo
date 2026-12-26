import BurrowCore
import Foundation
import Observation
import PotooInterface

@Observable
public final class FriendProfileModel: BurrowActing {
    public let burrow: Burrow
    public let id: PersonRef
    public private(set) var room: PotooInterface.FriendRoom?
    public private(set) var hostedRoom: RoomRef?
    public private(set) var isInvited = false
    public private(set) var safetyWords: [String]?
    public private(set) var isFavorite = false
    public var failure: BurrowError?

    private let services: AppServices
    private let friendsPlaying: FriendsPlaying

    public init(id: PersonRef, burrow: Burrow, services: AppServices, playing: FriendsPlaying) {
        self.id = id
        self.burrow = burrow
        self.services = services
        self.friendsPlaying = playing
    }

    public var person: Person? {
        burrow.friends.directory.people.values.first { $0.id.description == id.rawValue }
    }

    public var avatar: PlayerAvatar? { person.map { PlayerAvatar(of: $0) } }
    public var playing: PlayingStatus? { person.flatMap { friendsPlaying.playing($0.id) } }
    public var isFriend: Bool { person?.relation == .friend }
    public var isBlocked: Bool { person?.relation == .blocked }
    public var scope: Scope? { person.map { .pair($0.id) } }
    public var canJoin: Bool { room.map { $0.players < $0.capacity } ?? false }
    public var canInvite: Bool { isFriend && hostedRoom != nil }

    public var profileName: String? {
        guard let person, person.nickname != nil else { return nil }
        return person.profile.name
    }

    public var identityNeedsAttention: Bool {
        guard let person else { return false }
        return person.identity != .trusted
    }

    public var moments: [Moment] {
        guard let person else { return [] }
        return burrow.moments.feed.moments.filter { $0.author == person.id }
    }

    public func follow() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.followRooms() }
            group.addTask { await self.followFavorites() }
        }
    }

    private func followRooms() async {
        let changes = services.rooms.changes()
        await reloadRooms()
        for await change in changes {
            switch change {
            case .friendRooms, .state, .closed: await reloadRooms()
            case .diagnostics, .chat, .publicRooms: break
            }
        }
    }

    private func followFavorites() async {
        await FavoriteFriends.follow(on: burrow) { favorites in
            isFavorite = favorites.contains { $0.description == id.rawValue }
        }
    }

    public func invite() async -> Reason? {
        guard let hostedRoom else { return nil }
        do throws(Reason) {
            _ = try await services.rooms.invite(.person(id), to: hostedRoom)
            isInvited = true
            return nil
        } catch {
            return error
        }
    }

    public func setNickname(_ text: String) async {
        guard let person else { return }
        let nickname = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = nickname.isEmpty || nickname == person.profile.name ? nil : nickname
        guard value != person.nickname else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.friends.setNickname(value, for: person.id) }
    }

    public func setMuted(_ muted: Bool) async {
        guard let person else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.friends.setMuted(muted, person.id) }
    }

    public func setFavorite(_ favorite: Bool) async {
        guard let person, person.relation == .friend else { return }
        guard await perform({ () async throws(BurrowError) in try await FavoriteFriends.set(favorite, person.id, on: self.burrow) }) != nil else { return }
        isFavorite = favorite
    }

    public func setBlocked(_ blocked: Bool) async {
        guard let person else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.friends.setBlocked(blocked, person.id) }
    }

    public func remove() async -> Bool {
        guard let person else { return false }
        return await perform { () async throws(BurrowError) in try await self.burrow.friends.remove(person.id) } != nil
    }

    public func loadSafetyCode() async {
        guard let person else { return }
        let code = await perform { () async throws(BurrowError) in try await self.burrow.identity.safetyCode(with: person.id) }
        safetyWords = code?.words
    }

    public func confirmIdentity() async {
        guard let person else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.identity.confirmIdentity(of: person.id) }
    }

    private func reloadRooms() async {
        room = await services.rooms.friendRooms().first { $0.host == id }
        let hosted: RoomRef? = if let state = await services.rooms.hosted(), case .friends = state.kind, !state.seats.seats.contains(where: { $0.person == id }) {
            state.id
        } else {
            nil
        }
        if hosted != hostedRoom { isInvited = false }
        hostedRoom = hosted
    }
}
