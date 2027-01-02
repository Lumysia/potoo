import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class FriendsModel: BurrowActing {
    public let burrow: Burrow
    public var searchText = ""
    public private(set) var rooms: [PersonRef: PotooInterface.FriendRoom] = [:]
    public private(set) var gamesToJoinWith: [PersonRef: TitleID] = [:]
    public var failure: BurrowError?
    public var isOffline: Bool { connection.isOffline }
    public private(set) var favorites: Set<PersonID> = []

    private static let log = Log("chats")

    private let services: AppServices

    public let attachments: AttachmentStore
    private let hosts: BuildHostPeople
    private let connection: Connection

    public let playing: FriendsPlaying
    public let messages: MessageSearch

    public init(burrow: Burrow, services: AppServices, attachments: AttachmentStore, playing: FriendsPlaying, hosts: BuildHostPeople, connection: Connection) {
        self.connection = connection
        self.hosts = hosts
        self.playing = playing
        self.burrow = burrow
        self.services = services
        self.attachments = attachments
        messages = MessageSearch(burrow: burrow) { burrow.conversations.list.items.map(\.id).filter { !hosts.contains($0) } }
    }

    public var sections: [FriendSection] {
        let chats = Dictionary(uniqueKeysWithValues: burrow.conversations.list.items.map { ($0.id, $0) })
        let rows = friends.map { FriendRow(person: $0, chat: chats[.pair($0.id)], room: room(of: $0), playing: playing.playing($0.id), isFavorite: favorites.contains($0.id)) }
        return FriendSection.Status.allCases.compactMap { status in
            let inSection = rows.filter { $0.status == status }.sorted(by: FriendRow.listOrder)
            return inSection.isEmpty ? nil : FriendSection(status: status, rows: inSection)
        }
    }

    public var savedMessages: ChatListItem? {
        burrow.conversations.list.items.first { $0.id == .own }
    }

    public func showsSavedMessages(titled title: String) -> Bool {
        matches(title)
    }

    public var otherChats: [ChatListItem] {
        let friendIDs = Set(burrow.friends.directory.friends.map(\.id))
        return burrow.conversations.list.items.filter { chat in
            if chat.id == .own || hosts.contains(chat.id) { return false }
            if case .pair(let person) = chat.id, friendIDs.contains(person) { return false }
            return matches(Self.name(in: chat.title) ?? "")
        }
    }

    public var hasAnyone: Bool { !sections.isEmpty || !otherChats.isEmpty }

    private var friends: [Person] {
        people.filter { matches($0.displayName) || matches($0.profile.name) }
    }

    public var people: [Person] {
        burrow.friends.directory.friends.filter { !hosts.contains($0) }
    }

    public var requests: [Person] { burrow.friends.directory.requests }

    public var blocked: [Person] { burrow.friends.directory.blocked }

    public var sentRequests: [Person] { burrow.friends.directory.sentRequests.filter { !hosts.contains($0) } }

    public func lastTried(_ person: Person) -> Date? { burrow.friends.directory.lastTried[person.id] }

    public func isUndelivered(_ person: Person) -> Bool { burrow.friends.directory.undelivered.contains(person.id) }

    public static func name(in title: ChatTitle) -> String? {
        switch title {
        case .saved, .unknownGroup: nil
        case .person(let person): person.ofOther
        case .group(let name), .leftGroup(let name): name
        }
    }

    public func room(of person: Person) -> PotooInterface.FriendRoom? {
        rooms[PersonRef(person.id)]
    }

    public func follow() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.followRooms() }
            group.addTask { await self.followInstalls() }
            group.addTask { await self.followFavorites() }
        }
    }

    private func followRooms() async {
        let changes = services.rooms.changes()
        await reloadRooms()
        for await change in changes where change == .friendRooms {
            await reloadRooms()
        }
    }

    private func followFavorites() async {
        await FavoriteFriends.follow(on: burrow) { favorites = $0 }
    }

    public func open(_ scope: Scope) async -> ConversationView {
        let view = await burrow.conversations.open(scope)
        if view.messages.isEmpty {
            _ = await perform { () async throws(BurrowError) in try await view.loadOlder() }
        }
        return view
    }

    /// Brings older pages of a chat until the message is among them. False when it isn't there any more.
    public func load(_ message: MessageID, in view: ConversationView) async -> Bool {
        while !view.messages.contains(where: { $0.id == message }) {
            guard view.hasOlder, !Task.isCancelled else { return false }
            if view.isLoadingOlder {
                for await isLoading in Observations({ view.isLoadingOlder }) where !isLoading { break }
            } else if await perform({ () async throws(BurrowError) in try await view.loadOlder() }) == nil {
                return false
            }
        }
        return true
    }

    public func hasMessages(in scope: Scope) -> Bool {
        burrow.conversations.list.summaries[scope]?.last != nil
    }

    public func unread(in scope: Scope) -> Int {
        burrow.conversations.list.summaries[scope]?.unread ?? 0
    }

    public func markRead(in scope: Scope) async {
        guard unread(in: scope) > 0 else { return }
        _ = await perform { () async throws(BurrowError) in try await self.burrow.conversations.markRead(in: scope) }
    }

    public func keepRead(_ scope: Scope, isShown: Bool) async {
        guard isShown else { return Self.log.note("chat=\(scope.kind) not shown") }
        for await unread in Observations({ self.unread(in: scope) }) {
            Self.log.note("chat=\(scope.kind) unread=\(unread) \(unread > 0 ? "marking" : "nothing to mark")")
            await markRead(in: scope)
        }
    }

    public var groupCandidates: [Person] {
        people.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    public func createGroup(named name: String, with members: Set<PersonID>) async -> Scope? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !members.isEmpty else { return nil }
        let people = members.sorted().map { GroupMember(person: $0, role: .member) }
        let group = await perform { () async throws(BurrowError) in try await self.burrow.groups.create(name: name, members: people) }
        return group.map { Scope.group($0) }
    }

    public func actions(for scope: Scope) -> [ChatAction] {
        var actions: [ChatAction] = []
        if unread(in: scope) > 0 { actions.append(.markRead) }
        if let muted = isMuted(scope) { actions.append(muted ? .unmute : .mute) }
        if let person = person(in: scope), person.relation == .friend, !hosts.contains(person) {
            actions.append(favorites.contains(person.id) ? .unfavorite : .favorite)
        }
        if hasInfo(scope) { actions.append(.showInfo) }
        if hasMessages(in: scope) || outdatedGroup(in: scope) != nil { actions.append(.delete) }
        if let person = person(in: scope), person.relation == .friend, !hosts.contains(person) { actions.append(.removeFriend) }
        if case .group(let group) = scope, burrow.friends.directory.groups[group]?.myRole != nil { actions.append(.leaveGroup) }
        return actions
    }

    public func outdatedGroup(in scope: Scope) -> ChatGroup? {
        guard case .group(let id) = scope else { return nil }
        return burrow.friends.directory.groups[id].flatMap { $0.isOutdated ? $0 : nil }
    }

    private func isMuted(_ scope: Scope) -> Bool? {
        switch scope {
        case .own: nil
        case .pair: person(in: scope).flatMap { $0.relation == .friend ? $0.isMuted : nil }
        case .group(let id): burrow.friends.directory.groups[id].flatMap { $0.myRole == nil ? nil : $0.isMuted }
        }
    }

    private func hasInfo(_ scope: Scope) -> Bool {
        switch scope {
        case .own: false
        case .pair: person(in: scope) != nil
        case .group(let id): burrow.friends.directory.groups[id]?.myRole != nil
        }
    }

    public func setMuted(_ muted: Bool, in scope: Scope) async {
        switch scope {
        case .own: break
        case .pair(let person): _ = await perform { () async throws(BurrowError) in try await self.burrow.friends.setMuted(muted, person) }
        case .group(let group): _ = await perform { () async throws(BurrowError) in try await self.burrow.groups.setMuted(muted, group) }
        }
    }

    public func setFavorite(_ favorite: Bool, _ person: PersonID) async {
        let saved = await perform { () async throws(BurrowError) in try await FavoriteFriends.set(favorite, person, on: self.burrow) }
        guard saved != nil else { return }
        if favorite { favorites.insert(person) } else { favorites.remove(person) }
    }

    @discardableResult
    public func delete(_ scope: Scope) async -> Bool {
        guard await perform({ () async throws(BurrowError) in try await self.burrow.conversations.clear(scope) }) != nil else { return false }
        return scope == .own ? true : await perform { () async throws(BurrowError) in try await self.burrow.conversations.hide(scope) } != nil
    }

    public func removeFriend(_ person: PersonID) async -> Bool {
        await perform { () async throws(BurrowError) in try await self.burrow.friends.remove(person) } != nil
    }

    public func leave(_ group: GroupID) async -> Bool {
        await perform { () async throws(BurrowError) in try await self.burrow.groups.leave(group) } != nil
    }

    public func canSend(text: String, media: MediaSelection) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !media.isEmpty
    }

    public func send(_ text: String, media: MediaSelection, to scope: Scope, replying target: MessageID? = nil) async -> Bool {
        guard canSend(text: text, media: media) else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = Draft(.text(text), attachments: media.attachmentDrafts, replyTo: target)
        let sent = await perform { () async throws(BurrowError) in try await self.burrow.conversations.send(draft, to: scope) } != nil
        if sent { media.discardFiles() }
        return sent
    }

    public func edit(_ message: Message, to text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard message.content != .text(text) else { return true }
        return await perform { () async throws(BurrowError) in try await self.burrow.conversations.edit(message.id, to: .text(text)) }.map { true } ?? false
    }

    public func unsend(_ message: Message) async {
        _ = await perform { () async throws(BurrowError) in try await self.burrow.conversations.retract(message.id) }
    }

    public func deleteForMe(_ message: Message) async {
        _ = await perform { () async throws(BurrowError) in try await self.burrow.conversations.deleteForMe(message.id) }
    }

    public func forward(_ message: Message, to scope: Scope) async -> Bool {
        guard message.isWritten else { return false }
        let sent = await perform { () async throws(BurrowError) -> MessageID in
            let drafts = try await self.attachments.drafts(of: message.attachments)
            return try await self.burrow.conversations.send(Draft(message.content, attachments: drafts), to: scope)
        }
        return sent != nil
    }

    public func files(of message: Message) -> [URL]? {
        let urls = message.attachments.compactMap(attachments.bestFile(of:))
        return urls.isEmpty || urls.count != message.attachments.count ? nil : urls
    }

    public func person(in scope: Scope) -> Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    public func codeFinder() -> CodeFinder<Introduction> {
        CodeFinder { [burrow] text in
            await outcome { () async throws(BurrowError) in try await burrow.friends.lookUp(typed: text) }
        } fail: { [weak self] in self?.failure = $0 }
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
        let open = Dictionary(await services.rooms.friendRooms().map { ($0.host, $0) }, uniquingKeysWith: { first, _ in first })
        var games: [PersonRef: TitleID] = [:]
        for (host, room) in open { games[host] = await services.game(joining: room.pass) }
        guard !Task.isCancelled else { return }
        rooms = open
        gamesToJoinWith = games
    }

    private func followInstalls() async {
        for await title in services.installer.changes() where !rooms.isEmpty {
            if await services.installer.state(of: title).preparation == nil { await reloadRooms() }
        }
    }

    private func matches(_ text: String) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || text.localizedStandardContains(query)
    }
}

private extension Scope {
    var kind: String {
        switch self {
        case .own: "saved"
        case .pair: "pair"
        case .group: "group"
        }
    }
}

public enum ChatAction: Hashable, Sendable, CaseIterable {
    case markRead, mute, unmute, favorite, unfavorite, showInfo, delete, removeFriend, leaveGroup

    public var isDestructive: Bool {
        switch self {
        case .delete, .removeFriend, .leaveGroup: true
        case .markRead, .mute, .unmute, .favorite, .unfavorite, .showInfo: false
        }
    }
}

public struct FriendRow: Identifiable, Hashable, Sendable {
    public let person: Person
    public let chat: ChatListItem?
    public let room: PotooInterface.FriendRoom?
    public let playing: PlayingStatus?
    public let isFavorite: Bool

    public var id: PersonID { person.id }
    public var scope: Scope { .pair(person.id) }
    public var status: FriendSection.Status {
        if isFavorite { .favorites } else if playing != nil { .playing } else if person.presence.isOnline { .online } else { .offline }
    }
    public var canJoin: Bool { room.map { $0.players < $0.capacity } ?? false }

    static func listOrder(_ lhs: FriendRow, _ rhs: FriendRow) -> Bool {
        let (left, right) = (lhs.chat?.last?.sentAt, rhs.chat?.last?.sentAt)
        if left != right { return (left ?? .distantPast) > (right ?? .distantPast) }
        return lhs.person.displayName.localizedStandardCompare(rhs.person.displayName) == .orderedAscending
    }
}

public struct FriendSection: Identifiable, Hashable, Sendable {
    public enum Status: Int, CaseIterable, Hashable, Sendable {
        case favorites, playing, online, offline
    }

    public let status: Status
    public let rows: [FriendRow]

    public var id: Status { status }
}
