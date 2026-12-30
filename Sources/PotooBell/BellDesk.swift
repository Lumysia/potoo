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
    /// A call whose ringing was over before its bell came.
    public var isMissedCall: Bool
    public var badge: Int?
    /// The call to ring for, when this is the first of its bells.
    public var call: SystemCall?

    /// A call that rings or was dealt with already, or that nothing here is to tell of.
    public var tellsNothing: Bool { kind == .call && call == nil && (isRepeat || !isMissedCall) }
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
            let isOpen = place.pocket.isOpen(page.player)
            guard let note = note(of: notice, on: page, isOpen: isOpen, now: now) else { return .unknown }
            return isOpen ? .note(note) : .other(player: page.name, badge: note.badge)
        }
        return .unknown
    }

    /// What tells of a call the system didn't ring for: a notification, for the app too.
    public func refused(_ note: BellNote) -> BellNote {
        guard let call = note.call else { return note }
        place.pocket.showAsNotice(call.id, in: note.message.scope, for: call.player)
        var note = note
        note.badge = place.pocket.badge(with: note.message)
        return note
    }

    private func note(of notice: BellNotice, on page: PocketPage, isOpen: Bool, now: Date) -> BellNote? {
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
        let start = notice.content.flatMap(CallStart.init)
        let kind: NoticeKind = if pass != nil { .invitation } else if start != nil { .call } else { .message }
        let isRepeat = !place.pocket.claim(notice.message, for: page.player)
        let isStale = now.timeIntervalSince(notice.sentAt) > Self.life
        var isQuiet = isRepeat || isStale || page.off.contains(kind) || group?.isMuted ?? (!isInGroup && sender.isMuted)
        var call: SystemCall?
        let end = start.map { min($0.ringsUntil, now.addingTimeInterval(CallStart.ringing / .seconds(1))) }
        if !isQuiet, isOpen, page.takesCalls, let end, end > now, let link = scope.link {
            let ring = place.pocket.ring(in: scope, for: page.player, until: end, now: now)
            if ring.isFirst { call = SystemCall(id: ring.id, name: group?.name ?? sender.name, link: link, player: page.player, until: end) }
        }
        let isMissedCall = end.map { $0 <= now } ?? false
        if isOpen, start != nil, call == nil, !isMissedCall { isQuiet = true }
        return BellNote(
            message: notice.message,
            kind: kind,
            sender: sender,
            group: group,
            isInGroup: isInGroup,
            gist: notice.content.map { MessageGist($0, mediaTypes: notice.attachments) } ?? .unsaid,
            game: pass?.gameName,
            isCut: notice.isCut,
            thread: thread(of: kind, in: scope),
            link: scope.link,
            action: pass.flatMap { try? $0.link() },
            isQuiet: isQuiet,
            isRepeat: isRepeat,
            isMissedCall: isMissedCall,
            badge: isQuiet || call != nil ? nil : place.pocket.badge(with: notice.message),
            call: call
        )
    }

    private func thread(of kind: NoticeKind, in scope: Scope) -> String {
        switch kind {
        case .invitation: scope.invitationThread
        case .call: scope.callThread
        default: scope.thread
        }
    }
}
