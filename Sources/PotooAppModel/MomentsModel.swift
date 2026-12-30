import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

public struct MomentLikers: Hashable, Sendable {
    public var named: [PersonID]
    public var others: Int

    public init(named: [PersonID], others: Int) {
        self.named = named
        self.others = others
    }
}

public enum MomentShare: Hashable, Sendable {
    case allFriends
    case friendsExcept(Int)
    case friends(Int)
    case group(String)
}

@Observable
public final class MomentsModel: BurrowActing {
    public static let commentPreview = 2
    public static let namedLikers = 2
    public let burrow: Burrow
    public let media: AttachmentStore
    public let services: AppServices
    public var failure: BurrowError?
    public var searchText = ""
    public private(set) var page = 0
    public private(set) var loadingFailed = false
    /// The player's other devices that would show a limited post to friends added later. Nil until they have been checked.
    public private(set) var devicesWithoutLimits: [Device]?

    private let hosts: BuildHostPeople

    public init(burrow: Burrow, media: AttachmentStore, services: AppServices, hosts: BuildHostPeople) {
        self.hosts = hosts
        self.burrow = burrow
        self.media = media
        self.services = services
    }

    public func game(of moment: Moment) -> MomentGame? {
        guard let payload = moment.payload, payload.kind.rawValue == MomentGame.descriptor.name else { return nil }
        return try? MomentGame.decoded(from: payload.bytes, version: payload.version)
    }

    public func players(of game: MomentGame, postedBy author: PersonID) -> [PersonID] {
        let others = game.players.compactMap { PersonID($0) }.filter { $0 != author }
        return others.filter(isMine) + others.filter { !isMine($0) }
    }

    public func playedGames() async -> [MomentGame] {
        guard case .success(let records) = await outcome({ () async throws(Reason) in try await self.services.sessions.records(of: nil) }) else { return [] }
        var seen = Set<TitleID>()
        var games: [MomentGame] = []
        for record in records where record.played > .zero && seen.insert(record.title).inserted {
            guard let item = await services.library.item(record.title) else { continue }
            let players = (record.playedWith ?? []).sorted { $0.rawValue < $1.rawValue }
            games.append(MomentGame(title: record.title, gameName: item.entry.name.resolved(), players: players, played: record.played, ended: record.ended))
        }
        return games
    }

    public var moments: [Moment] { burrow.moments.feed.moments }

    public var shown: [Moment] {
        let query = SearchQuery(searchText)
        guard !query.isEmpty else { return moments }
        return moments.filter { query.matches($0.text, person($0.author)?.displayName, game(of: $0)?.gameName) }
    }

    public func posts(by author: PersonID) -> [Moment] {
        moments.filter { $0.author == author }
    }

    public func name(of person: PersonID) -> PersonName {
        burrow.friends.directory.name(of: person)
    }

    public func person(_ id: PersonID) -> Person? {
        burrow.friends.directory.person(id)
    }

    public func isMine(_ person: PersonID) -> Bool {
        person == burrow.identity.me
    }

    private var friendIDs: Set<PersonID> {
        hosts.friends(in: burrow)
    }

    public func isLiked(_ moment: Moment) -> Bool {
        moment.likes.contains(burrow.identity.me)
    }

    public func likers(of moment: Moment) -> MomentLikers {
        let me = burrow.identity.me
        let friends = moment.likes
            .compactMap { id in person(id).map { (id, $0.displayName) } }
            .filter { $0.0 != me }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
            .map(\.0)
        let named = Array(((moment.likes.contains(me) ? [me] : []) + friends).prefix(Self.namedLikers))
        return MomentLikers(named: named, others: moment.likes.count - named.count)
    }

    public func share(of moment: Moment) -> MomentShare? {
        switch moment.audience {
        case .friends(let people)?:
            if let reach = moment.reach {
                guard reach.isForEveryone else { return .friends(people.count) }
                return reach.except.isEmpty ? .allFriends : .friendsExcept(reach.except.count)
            }
            let friends = friendIDs
            return !friends.isEmpty && friends.isSubset(of: people) ? .allFriends : .friends(people.count)
        case .group(let id)?:
            return burrow.friends.directory.groups[id].map { .group($0.name) }
        case nil:
            return nil
        }
    }

    public func previewComments(of moment: Moment) -> [MomentComment] {
        Array(moment.comments.suffix(Self.commentPreview))
    }

    public func hiddenCommentCount(of moment: Moment) -> Int {
        max(0, moment.comments.count - Self.commentPreview)
    }

    public func repliedTo(_ comment: MomentComment, in moment: Moment) -> PersonID? {
        guard let id = comment.replyTo else { return nil }
        return moment.comments.first { $0.id == id }?.author
    }

    public func toggleLike(_ moment: Moment) async {
        await perform { () async throws(BurrowError) in try await self.burrow.moments.setLiked(!self.isLiked(moment), moment.id) }
    }

    public func delete(_ moment: Moment) async {
        await perform { () async throws(BurrowError) in try await self.burrow.moments.delete(moment.id) }
    }

    public func canDelete(_ comment: MomentComment, in moment: Moment) -> Bool {
        isMine(comment.author) || isMine(moment.author)
    }

    public func delete(_ comment: MomentComment, in moment: Moment) async {
        await perform { () async throws(BurrowError) in try await self.burrow.moments.deleteComment(comment.id, on: moment.id) }
    }

    public func canSend(text: String, media: MediaSelection, game: MomentGame? = nil) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !media.isEmpty || game != nil
    }

    public func comment(_ text: String, media selection: MediaSelection, on moment: Moment, replyingTo reply: MomentComment? = nil) async -> Bool {
        guard canSend(text: text, media: selection) else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let drafts = selection.attachmentDrafts
        let sent = await perform { () async throws(BurrowError) in try await self.burrow.moments.comment(text, attachments: drafts, replyTo: reply?.id, on: moment.id) } != nil
        if sent { selection.discardFiles() }
        return sent
    }

    public func post(_ text: String, media selection: MediaSelection, game: MomentGame? = nil, to audience: PostAudience = .allFriends) async -> Bool {
        guard canSend(text: text, media: selection, game: game), audience.hasReaders else { return false }
        if audience.isLimited {
            await checkDevices()
            guard canLimitPosts else {
                failure = .appNeedsUpdate
                return false
            }
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let readers = audience.readers(among: friendIDs)
        let drafts = selection.attachmentDrafts
        let payload = game.flatMap { try? AppPayload($0) }
        let note: AppPayload?
        do {
            note = try audience.note.map { reach throws(Reason) in try AppPayload(reach) }
        } catch {
            failure = .tooLarge(limit: PostReach.descriptor.maximumBytes)
            return false
        }
        let sent = await perform { () async throws(BurrowError) in _ = try await self.burrow.moments.post(text, attachments: drafts, payload: payload, authorNote: note, to: readers) } != nil
        if sent { selection.discardFiles() }
        return sent
    }

    public var canLimitPosts: Bool { devicesWithoutLimits?.isEmpty == true }

    public func checkDevices() async {
        let details = (try? await burrow.data.values(in: PerDeviceRecords<DeviceDetails>(DeviceDetails.self))) ?? [:]
        devicesWithoutLimits = burrow.identity.devices.all.filter { !$0.isThisDevice && details[$0.id]?.limitsPosts != true }
    }

    public func people(for moment: Moment) -> [PersonID] {
        let readers: Set<PersonID> = switch moment.audience {
        case .friends(let people)?: people
        case .group(let id)?: Set(burrow.friends.directory.groups[id]?.members.map(\.person) ?? [])
        case nil: []
        }
        return sorted(readers.subtracting([burrow.identity.me]))
    }

    public func isForFriendsAddedLater(_ moment: Moment) -> Bool {
        guard case .friends? = moment.audience, !moment.awaitsAuthorNote else { return false }
        return moment.authorNote == nil || moment.reach?.isForEveryone == true
    }

    public var postableGroups: [ChatGroup] {
        burrow.friends.directory.myGroups
            .filter { group in !group.isOutdated && group.myRole.map { $0 >= .member } == true }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func groupName(_ id: GroupID) -> String? {
        burrow.friends.directory.groups[id]?.name
    }

    public func leftOut(of moment: Moment) -> [PersonID] {
        sorted(Set(moment.reach?.except.compactMap { PersonID($0) } ?? []))
    }

    private func sorted(_ people: Set<PersonID>) -> [PersonID] {
        people.sorted { (name(of: $0).ofOther ?? "").localizedStandardCompare(name(of: $1).ofOther ?? "") == .orderedAscending }
    }

    /// Loads older posts until `moment` is there. False only when no page has it, so it is gone.
    public func find(_ moment: Moment.ID) async -> Bool {
        let feed = burrow.moments.feed
        while !feed.moments.contains(where: { $0.id == moment }) {
            guard feed.hasOlder else { return false }
            if feed.isLoadingOlder {
                guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return true }
            } else {
                await loadOlder()
                guard !loadingFailed, !Task.isCancelled else { return true }
            }
        }
        return true
    }

    public func loadOlder() async {
        let feed = burrow.moments.feed
        guard feed.hasOlder, !feed.isLoadingOlder, !Task.isCancelled else { return }
        switch await outcome(function: #function, { () async throws(BurrowError) in try await feed.loadOlder() }) {
        case .success:
            loadingFailed = false
            page += 1
        case .failure(let error):
            guard !Task.isCancelled else { return }
            loadingFailed = true
            failure = error
        }
    }
}
