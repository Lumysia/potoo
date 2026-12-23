import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.AppPayload
import struct BurrowCore.KindName
import struct BurrowCore.Moment
import enum BurrowCore.MomentAudience
import struct BurrowCore.MomentComment
import struct BurrowCore.Person
import typealias BurrowCore.PersonID
import enum BurrowCore.PersonName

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
    case friends(Int)
    case group(String)
}

@Observable
public final class MomentsModel {
    public static let commentPreview = 2
    public static let namedLikers = 2
    public static let recentGameCount = 6

    public let burrow: Burrow
    public let media: AttachmentStore
    public let services: AppServices
    public var failure: BurrowError?
    public var searchText = ""
    public private(set) var page = 0
    public private(set) var loadingFailed = false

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

    public func players(of game: MomentGame, postedBy author: BurrowCore.PersonID) -> [BurrowCore.PersonID] {
        let others = game.players.compactMap { BurrowCore.PersonID($0.rawValue) }.filter { $0 != author }
        return others.filter(isMine) + others.filter { !isMine($0) }
    }

    public func recentGames() async -> [MomentGame] {
        guard case .success(let records) = await outcome({ () async throws(Reason) in try await self.services.sessions.records(of: nil) }) else { return [] }
        var seen = Set<TitleID>()
        var games: [MomentGame] = []
        for record in records where record.played > .zero && seen.insert(record.title).inserted {
            guard let item = await services.library.item(record.title) else { continue }
            let players = (record.playedWith ?? []).sorted { $0.rawValue < $1.rawValue }
            games.append(MomentGame(title: record.title, gameName: item.entry.name.resolved(), players: players, played: record.played, ended: record.ended))
            if games.count == Self.recentGameCount { break }
        }
        return games
    }

    public var moments: [Moment] { burrow.moments.feed.moments }

    public var shown: [Moment] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return moments }
        return moments.filter { moment in
            moment.text.localizedStandardContains(query) || person(moment.author)?.displayName.localizedStandardContains(query) == true
        }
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

    private var friendIDs: Set<BurrowCore.PersonID> {
        Set(burrow.friends.directory.friends.filter { !hosts.contains($0) }.map(\.id))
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
            let friends = friendIDs
            return !friends.isEmpty && friends.isSubset(of: people) ? .allFriends : .friends(people.count)
        case .group(let id)?:
            return burrow.friends.directory.groups[id].map { .group($0.name) }
        case nil:
            return nil
        }
    }

    /// The latest comments, which the feed shows under a moment; the moment's own page has them all.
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
        await run { () async throws(BurrowError) in try await self.burrow.moments.setLiked(!self.isLiked(moment), moment.id) }
    }

    public func delete(_ moment: Moment) async {
        await run { () async throws(BurrowError) in try await self.burrow.moments.delete(moment.id) }
    }

    public func canDelete(_ comment: MomentComment, in moment: Moment) -> Bool {
        isMine(comment.author) || isMine(moment.author)
    }

    public func delete(_ comment: MomentComment, in moment: Moment) async {
        await run { () async throws(BurrowError) in try await self.burrow.moments.deleteComment(comment.id, on: moment.id) }
    }

    public func canSend(text: String, media: MediaSelection, game: MomentGame? = nil) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !media.isEmpty || game != nil
    }

    public func comment(_ text: String, media selection: MediaSelection, on moment: Moment, replyingTo reply: MomentComment? = nil) async -> Bool {
        guard canSend(text: text, media: selection) else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let drafts = selection.attachmentDrafts
        let sent = await run { () async throws(BurrowError) in try await self.burrow.moments.comment(text, attachments: drafts, replyTo: reply?.id, on: moment.id) }
        if sent { selection.discardFiles() }
        return sent
    }

    public func post(_ text: String, media selection: MediaSelection, game: MomentGame? = nil) async -> Bool {
        guard canSend(text: text, media: selection, game: game) else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let everyone = MomentAudience.friends(friendIDs)
        let drafts = selection.attachmentDrafts
        let payload = game.flatMap { game in (try? game.encoded()).map { AppPayload(kind: KindName(MomentGame.descriptor.name), version: MomentGame.descriptor.version, bytes: $0) } }
        let sent = await run { () async throws(BurrowError) in _ = try await self.burrow.moments.post(text, attachments: drafts, payload: payload, to: everyone) }
        if sent { selection.discardFiles() }
        return sent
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

    @discardableResult
    private func run(function: String = #function, _ action: () async throws(BurrowError) -> Void) async -> Bool {
        guard case .failure(let error) = await outcome(function: function, action) else { return true }
        failure = error
        return false
    }
}
