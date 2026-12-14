import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.AttachmentDraft
import struct BurrowCore.Moment
import enum BurrowCore.MomentAudience
import struct BurrowCore.MomentComment
import struct BurrowCore.Person
import typealias BurrowCore.PersonID
import enum BurrowCore.PersonName

public enum MomentShare: Hashable, Sendable {
    case allFriends
    case friends(Int)
    case group(String)
}

@Observable
public final class MomentsModel {
    public static let commentPreview = 3

    public let burrow: Burrow
    public let media: AttachmentStore
    public var failure: BurrowError?

    public init(burrow: Burrow, mediaFolder: URL) {
        self.burrow = burrow
        media = AttachmentStore(burrow: burrow, folder: mediaFolder)
        AttachmentStore.prune(folder: mediaFolder, olderThan: Date().addingTimeInterval(-32 * 86_400))
    }

    public var moments: [Moment] { burrow.moments.feed.moments }

    public func name(of person: PersonID) -> PersonName {
        burrow.friends.directory.name(of: person)
    }

    public func person(_ id: PersonID) -> Person? {
        burrow.friends.directory.person(id)
    }

    public func isMine(_ person: PersonID) -> Bool {
        person == burrow.identity.me
    }

    public func isLiked(_ moment: Moment) -> Bool {
        moment.likes.contains(burrow.identity.me)
    }

    public func share(of moment: Moment) -> MomentShare? {
        switch moment.audience {
        case .friends(let people)?:
            let friends = Set(burrow.friends.directory.friends.map(\.id))
            return !friends.isEmpty && friends.isSubset(of: people) ? .allFriends : .friends(people.count)
        case .group(let id)?:
            return burrow.friends.directory.groups[id].map { .group($0.name) }
        case nil:
            return nil
        }
    }

    public func shownComments(of moment: Moment, expanded: Bool) -> [MomentComment] {
        expanded ? moment.comments : Array(moment.comments.suffix(Self.commentPreview))
    }

    public func hiddenCommentCount(of moment: Moment, expanded: Bool) -> Int {
        expanded ? 0 : max(0, moment.comments.count - Self.commentPreview)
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

    public func canSend(text: String, media: MediaSelection) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !media.isEmpty
    }

    public func comment(_ text: String, media selection: MediaSelection, on moment: Moment, replyingTo reply: MomentComment? = nil) async -> Bool {
        guard canSend(text: text, media: selection) else { return false }
        failure = nil
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let drafts = Self.attachments(of: selection)
        await run { () async throws(BurrowError) in try await self.burrow.moments.comment(text, attachments: drafts, replyTo: reply?.id, on: moment.id) }
        return finished(selection)
    }

    public func post(_ text: String, media selection: MediaSelection) async -> Bool {
        guard canSend(text: text, media: selection) else { return false }
        failure = nil
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let everyone = MomentAudience.friends(Set(burrow.friends.directory.friends.map(\.id)))
        let drafts = Self.attachments(of: selection)
        await run { () async throws(BurrowError) in _ = try await self.burrow.moments.post(text, attachments: drafts, to: everyone) }
        return finished(selection)
    }

    public func loadOlder() async {
        await run { () async throws(BurrowError) in try await self.burrow.moments.feed.loadOlder() }
    }

    private static func attachments(of selection: MediaSelection) -> [AttachmentDraft] {
        selection.items.map { AttachmentDraft(source: .copy($0.url), name: $0.name, mediaType: $0.mediaType, thumbnail: $0.preview) }
    }

    private func finished(_ selection: MediaSelection) -> Bool {
        guard failure == nil else { return false }
        for item in selection.items { try? FileManager.default.removeItem(at: item.url) }
        return true
    }

    private func run(function: String = #function, _ action: () async throws(BurrowError) -> Void) async {
        if case .failure(let error) = await outcome(function: function, action) { failure = error }
    }
}
