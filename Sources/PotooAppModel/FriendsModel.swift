import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.ChatListItem
import enum BurrowCore.ChatTitle
import class BurrowCore.ConversationView
import struct BurrowCore.FriendCode
import struct BurrowCore.Introduction
import struct BurrowCore.Person
import enum BurrowCore.Presence
import enum BurrowCore.Scope

@Observable
public final class FriendsModel {
    public let burrow: Burrow
    public var searchText = ""
    public private(set) var rooms: [PotooInterface.PersonID: FriendRoom] = [:]
    public var failure: BurrowError?

    private let services: AppServices
    private let log = Log("friends")

    public init(burrow: Burrow, services: AppServices) {
        self.burrow = burrow
        self.services = services
    }

    public var chats: [ChatListItem] {
        burrow.conversations.list.items.filter { matches(Self.name(in: $0.title) ?? "") }
    }

    public var friends: [Person] {
        burrow.friends.directory.friends.filter { matches($0.displayName) }
    }

    public var requests: [Person] { burrow.friends.directory.requests }

    public static func name(in title: ChatTitle) -> String? {
        switch title {
        case .saved, .unknownGroup, .person(.me): nil
        case .person(.friend(let name)), .person(.known(let name)), .group(let name), .leftGroup(let name): name
        case .person(.stranger(let shortCode)): shortCode
        }
    }

    public func playing(_ person: Person) -> String? {
        guard case .online(let activity?) = person.presence else { return nil }
        return try? PlayingStatus.decoded(from: activity.payload, version: PlayingStatus.descriptor.version).gameName
    }

    public func room(of person: Person) -> FriendRoom? {
        rooms[PotooInterface.PersonID(person.id.description)]
    }

    public func follow() async {
        await reloadRooms()
        for await change in services.rooms.changes() where change == .friendRooms {
            await reloadRooms()
        }
    }

    /// Opens a chat with its latest page of messages already loaded, as a chat is shown.
    public func open(_ scope: Scope) async -> ConversationView {
        let view = await burrow.conversations.open(scope)
        if view.messages.isEmpty {
            _ = await perform { () async throws(BurrowError) in try await view.loadOlder() }
        }
        return view
    }

    /// Marks what others said in a chat that is on screen as read, which also clears its unread
    /// count and sends read receipts where the person allows them.
    public func markRead(in view: ConversationView) async {
        let me = burrow.identity.me
        let unread = view.unread.filter { $0.sender != me }.map(\.id)
        guard !unread.isEmpty else { return }
        _ = await perform { () async throws(BurrowError) in try await self.burrow.conversations.markRead(unread) }
    }

    public func lookUp(code text: String) async -> Introduction? {
        guard let code = FriendCode(text) else {
            log.problem("lookup by code: not a friend code")
            failure = .invalid
            return nil
        }
        return await lookedUp(by: "code") { () async throws(BurrowError) in try await self.burrow.friends.lookUp(code: code) }
    }

    public func lookUp(link: URL) async -> Introduction? {
        await lookedUp(by: "link") { () async throws(BurrowError) in try await self.burrow.friends.lookUp(invite: link) }
    }

    public func sendRequest(to introduction: Introduction) async -> Bool {
        await perform { () async throws(BurrowError) in try await self.burrow.friends.sendRequest(to: introduction) } != nil
    }

    public func accept(_ person: Person) async {
        _ = await perform { () async throws(BurrowError) in try await self.burrow.friends.accept(person.id) }
    }

    public func decline(_ person: Person) async {
        _ = await perform { () async throws(BurrowError) in try await self.burrow.friends.decline(person.id) }
    }

    private func reloadRooms() async {
        rooms = Dictionary(await services.rooms.friendRooms(title: nil).map { ($0.host, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func matches(_ text: String) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || text.localizedStandardContains(query)
    }

    private func lookedUp(by way: String, _ action: () async throws(BurrowError) -> Introduction) async -> Introduction? {
        let clock = ContinuousClock()
        let start = clock.now
        let found = await perform(action)
        let ms = (clock.now - start).milliseconds
        if found == nil {
            log.problem("lookup by \(way) failed: \(failure.map { "\($0)" } ?? "none") in \(ms) ms")
        } else {
            log.note("lookup by \(way) found someone in \(ms) ms")
        }
        return found
    }

    private func perform<T>(_ action: () async throws(BurrowError) -> T) async -> T? {
        switch await outcome(action) {
        case .success(let value): return value
        case .failure(let error):
            failure = error
            return nil
        }
    }
}
