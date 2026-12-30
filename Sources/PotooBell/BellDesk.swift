import BurrowCore
import Foundation
import PotooInterface

/// What a bell says, ready to be shown.
public struct BellNote: Hashable, Sendable {
    /// Marks a notification that shows nothing while the app is in front.
    public static let quietKey = "quiet"

    public var message: MessageID
    public var kind: NoticeKind
    public var sender: PocketPage.Contact
    public var group: PocketPage.Group?
    /// Whether it was written in a group, which `group` lacks when the app hasn't met it yet.
    public var isInGroup: Bool
    public var gist: MessageGist
    /// The game a room invitation is for.
    public var game: String?
    public var isCut: Bool
    public var thread: String
    public var link: URL?
    public var action: URL?
    /// Shown without a sound or the badge: a muted chat, a kind the player switched off, a
    /// message the app already showed, or one too old to have been on its way until now.
    public var isQuiet: Bool
    /// Whether the app showed this message first; its notification then goes for this one.
    public var isRepeat: Bool
    public var badge: Int?
}

public enum BellAnswer: Hashable, Sendable {
    case note(BellNote)
    /// For a player who isn't the open one: whose it is, and nothing of what it says.
    case other(player: String, badge: Int?)
    /// No key here opens it, or it claims a group its sender isn't in.
    case unknown
}

public struct BellDesk: Sendable {
    /// Burrow rings for a message for a day, and the push service keeps a bell for one more.
    static let life: TimeInterval = 2 * 24 * 3600

    private let place: BellPlace

    public init(_ place: BellPlace) {
        self.place = place
    }

    public func open(_ bell: Data, now: Date = Date()) -> BellAnswer {
        for page in place.pocket.all() {
            guard let notice = place.secrets.reader(of: page.player)?.open(bell) else { continue }
            guard let note = note(of: notice, on: page, now: now) else { return .unknown }
            return place.pocket.isOpen(page.player) ? .note(note) : .other(player: page.name, badge: note.badge)
        }
        return .unknown
    }

    private func note(of notice: BellNotice, on page: PocketPage, now: Date) -> BellNote? {
        guard let sender = page.friends.first(where: { $0.id == notice.author }) else { return nil }
        let scope = notice.message.scope
        var group: PocketPage.Group?
        var isInGroup = false
        if case .group(let id) = scope {
            isInGroup = true
            group = page.groups.first { $0.id == id }
            if let group, !group.members.contains(notice.author) { return nil }
        }
        let pass = notice.content?.invitation
        let kind: NoticeKind = pass == nil ? .message : .invitation
        let isRepeat = !place.pocket.claim(notice.message, for: page.player)
        let isStale = now.timeIntervalSince(notice.sentAt) > Self.life
        let isQuiet = isRepeat || isStale || page.off.contains(kind) || group?.isMuted ?? (!isInGroup && sender.isMuted)
        return BellNote(
            message: notice.message,
            kind: kind,
            sender: sender,
            group: group,
            isInGroup: isInGroup,
            gist: notice.content.map { MessageGist($0, mediaTypes: notice.attachments) } ?? .unsaid,
            game: pass?.gameName,
            isCut: notice.isCut,
            thread: pass == nil ? scope.thread : scope.invitationThread,
            link: scope.link,
            action: pass.flatMap { try? $0.link() },
            isQuiet: isQuiet,
            isRepeat: isRepeat,
            badge: isQuiet ? nil : place.pocket.badge(with: notice.message)
        )
    }
}
