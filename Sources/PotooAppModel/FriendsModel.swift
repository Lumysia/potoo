import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.ChatListItem
import struct BurrowCore.Attachment
import struct BurrowCore.AttachmentDraft
import struct BurrowCore.Draft
import enum BurrowCore.MessageContent
import struct BurrowCore.Message
import struct BurrowCore.MessageID
import enum BurrowCore.ChatTitle
import class BurrowCore.ConversationView
import struct BurrowCore.Introduction
import typealias BurrowCore.GroupID
import struct BurrowCore.GroupMember
import struct BurrowCore.Person
import typealias BurrowCore.PersonID
import enum BurrowCore.Presence
import enum BurrowCore.Scope

@Observable
public final class FriendsModel {
    public let burrow: Burrow
    public var searchText = ""
    public private(set) var rooms: [PotooInterface.PersonID: FriendRoom] = [:]
    public var failure: BurrowError?
    /// True while the device has no network: friends, chats and rooms wait until it is back.
    public private(set) var isOffline = false
    /// The friends kept at the top of the list, the same on all of the player's devices.
    public private(set) var favorites: Set<BurrowCore.PersonID> = []

    private static let log = Log("chats")

    private let services: AppServices

    public let attachments: AttachmentStore
    private let hosts: BuildHostPeople

    public let playing: FriendsPlaying

    public init(burrow: Burrow, services: AppServices, attachments: AttachmentStore, playing: FriendsPlaying, hosts: BuildHostPeople) {
        self.hosts = hosts
        self.playing = playing
        self.burrow = burrow
        self.services = services
        self.attachments = attachments
    }

    /// One row per friend, with the chat they share when there is one: favourites first, the others
    /// grouped by what they are doing; empty groups are left out.
    public var sections: [FriendSection] {
        let chats = Dictionary(uniqueKeysWithValues: burrow.conversations.list.items.map { ($0.id, $0) })
        let rows = friends.map { FriendRow(person: $0, chat: chats[.pair($0.id)], room: room(of: $0), playing: playing.playing($0.id), isFavorite: favorites.contains($0.id)) }
        return FriendSection.Status.allCases.compactMap { status in
            let inSection = rows.filter { $0.status == status }.sorted(by: FriendRow.listOrder)
            return inSection.isEmpty ? nil : FriendSection(status: status, rows: inSection)
        }
    }

    /// The chat with yourself, synced across your own devices; nil until something is saved in it.
    public var savedMessages: ChatListItem? {
        burrow.conversations.list.items.first { $0.id == .own }
    }

    /// Whether the pinned Saved Messages row fits the search: it always shows when nothing is searched.
    public func showsSavedMessages(titled title: String) -> Bool {
        matches(title)
    }

    /// Chats that are not with a friend: groups and people who are no longer friends.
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
        people.filter { matches($0.displayName) }
    }

    /// The friends who are people: a build host is in Burrow's friend list without being one.
    public var people: [Person] {
        burrow.friends.directory.friends.filter { !hosts.contains($0) }
    }

    public var requests: [Person] { burrow.friends.directory.requests }

    public var blocked: [Person] { burrow.friends.directory.blocked }

    public var sentRequests: [Person] { burrow.friends.directory.sentRequests.filter { !hosts.contains($0) } }

    /// When this device last tried to deliver what it still owes the person, such as a sent
    /// request; `nil` once one of their devices answered.
    public func lastTried(_ person: Person) -> Date? { burrow.friends.directory.lastTried[person.id] }

    public static func name(in title: ChatTitle) -> String? {
        switch title {
        case .saved, .unknownGroup, .person(.me): nil
        case .person(.friend(let name)), .person(.known(let name)), .group(let name), .leftGroup(let name): name
        case .person(.stranger(let shortCode)): shortCode
        }
    }

    public func room(of person: Person) -> FriendRoom? {
        rooms[PotooInterface.PersonID(person.id.description)]
    }

    public func follow() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.followRooms() }
            group.addTask { await self.followConnectivity() }
            group.addTask { await self.followFavorites() }
        }
    }

    private func followRooms() async {
        await reloadRooms()
        for await change in services.rooms.changes() where change == .friendRooms {
            await reloadRooms()
        }
    }

    private func followConnectivity() async {
        for await online in services.system.device.connectivity() {
            isOffline = !online
        }
    }

    private func followFavorites() async {
        await FavoriteFriends.follow(on: burrow) { favorites = $0 }
    }

    /// Opens a chat with its latest page of messages already loaded, as a chat is shown.
    public func open(_ scope: Scope) async -> ConversationView {
        let view = await burrow.conversations.open(scope)
        if view.messages.isEmpty {
            _ = await perform { () async throws(BurrowError) in try await view.loadOlder() }
        }
        return view
    }

    /// What the chat list counts as unread in a chat, whether or not its messages are loaded.
    public func unread(in scope: Scope) -> Int {
        burrow.conversations.list.summaries[scope]?.unread ?? 0
    }

    /// Marks everything others said in a chat as read, which also clears its unread count and
    /// sends read receipts where the person allows them.
    public func markRead(in scope: Scope) async {
        guard unread(in: scope) > 0 else { return }
        _ = await perform { () async throws(BurrowError) in try await self.burrow.conversations.markRead(in: scope) }
    }

    /// Keeps a chat read for as long as the task runs while it is shown, which is when it is on
    /// screen loaded and the app is in front: what is unread when it starts and every message
    /// that comes meanwhile is marked read as the chat list counts it.
    public func keepRead(_ scope: Scope, isShown: Bool) async {
        guard isShown else { return Self.log.note("chat=\(scope.kind) not shown") }
        for await unread in Observations({ self.unread(in: scope) }) {
            Self.log.note("chat=\(scope.kind) unread=\(unread) \(unread > 0 ? "marking" : "nothing to mark")")
            await markRead(in: scope)
        }
    }

    /// Every friend, whatever the search says: who a new group can be made of.
    public var groupCandidates: [Person] {
        people.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Makes a group of the friends picked and returns its chat; the player is its admin.
    public func createGroup(named name: String, with members: Set<BurrowCore.PersonID>) async -> Scope? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !members.isEmpty else { return nil }
        let people = members.sorted().map { GroupMember(person: $0, role: .member) }
        let group = await perform { () async throws(BurrowError) in try await self.burrow.groups.create(name: name, members: people) }
        return group.map { Scope.group($0) }
    }

    /// What can be done with a chat from its row, its header and its menus, in the order they are
    /// listed; only what applies to it now.
    public func actions(for scope: Scope) -> [ChatAction] {
        var actions: [ChatAction] = []
        if unread(in: scope) > 0 { actions.append(.markRead) }
        if let muted = isMuted(scope) { actions.append(muted ? .unmute : .mute) }
        if let person = person(in: scope), person.relation == .friend, !hosts.contains(person) {
            actions.append(favorites.contains(person.id) ? .unfavorite : .favorite)
        }
        if hasInfo(scope) { actions.append(.showInfo) }
        if burrow.conversations.list.summaries[scope]?.last != nil { actions.append(.delete) }
        if let person = person(in: scope), person.relation == .friend, !hosts.contains(person) { actions.append(.removeFriend) }
        if case .group(let group) = scope, burrow.friends.directory.groups[group]?.myRole != nil { actions.append(.leaveGroup) }
        return actions
    }

    /// Whether a chat is muted, or nil when it can't be: Saved Messages, a group the player
    /// left, someone who isn't a friend.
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

    /// Keeps a friend at the top of the list on all of the player's devices, or puts them back
    /// with the others.
    public func setFavorite(_ favorite: Bool, _ person: BurrowCore.PersonID) async {
        let saved = await perform { () async throws(BurrowError) in try await FavoriteFriends.set(favorite, person, on: self.burrow) }
        guard saved != nil else { return }
        if favorite { favorites.insert(person) } else { favorites.remove(person) }
    }

    /// Deletes a chat's messages from all the player's devices and takes it off the list until
    /// someone writes again; Saved Messages and friends keep their row, empty.
    @discardableResult
    public func delete(_ scope: Scope) async -> Bool {
        guard await perform({ () async throws(BurrowError) in try await self.burrow.conversations.clear(scope) }) != nil else { return false }
        return scope == .own ? true : await perform { () async throws(BurrowError) in try await self.burrow.conversations.hide(scope) } != nil
    }

    public func removeFriend(_ person: BurrowCore.PersonID) async -> Bool {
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

    /// Puts a copy of the message in Saved Messages; photos and videos go along once their files are on this device.
    public func saveToSavedMessages(_ message: Message) async {
        let drafts = message.attachments.compactMap { attachment in
            localFile(of: attachment).map { file in
                AttachmentDraft(source: .copy(file), name: attachment.name, mediaType: attachment.mediaType, thumbnail: attachment.thumbnail, original: localOriginal(of: attachment))
            }
        }
        let draft = Draft(message.content, attachments: drafts)
        _ = await perform { () async throws(BurrowError) in try await self.burrow.conversations.send(draft, to: .own) }
    }

    /// The files of a message's photos and videos, when every one is on this device: what Share hands over.
    public func files(of message: Message) -> [URL]? {
        let urls = message.attachments.compactMap(attachments.bestFile(of:))
        return urls.isEmpty || urls.count != message.attachments.count ? nil : urls
    }

    public func person(in scope: Scope) -> Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    public func lookUp(code text: String) async -> Introduction? {
        await perform { () async throws(BurrowError) in try await self.burrow.friends.lookUp(typed: text) }
    }

    public func lookUp(link: URL) async -> Introduction? {
        await perform { () async throws(BurrowError) in try await self.burrow.friends.lookUp(invite: link) }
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

    private func localFile(of attachment: Attachment) -> URL? {
        if case .ready(let url) = attachments.state(of: attachment) { url } else { nil }
    }

    private func localOriginal(of attachment: Attachment) -> AttachmentDraft.Original? {
        guard let original = attachment.original, case .ready(let url) = attachments.originalState(of: attachment) else { return nil }
        return AttachmentDraft.Original(source: .copy(url), name: original.name, mediaType: original.mediaType)
    }

    private func perform<T>(function: String = #function, _ action: () async throws(BurrowError) -> T) async -> T? {
        switch await outcome(function: function, action) {
        case .success(let value): return value
        case .failure(let error):
            failure = error
            return nil
        }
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

    /// Whether the action ends something and asks first.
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
    public let room: FriendRoom?
    public let playing: PlayingStatus?
    public let isFavorite: Bool

    public var id: BurrowCore.PersonID { person.id }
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
