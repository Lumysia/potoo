import BurrowCore
import Foundation
import Observation
import PotooBell
import PotooBurrow
import PotooInterface

public enum GameNotice: Hashable, Sendable {
    case ready
    case failed
    case update

    init?(from before: InstallState, to after: InstallState) {
        if after.preparation?.isWorking == false, before.preparation?.isWorking != false {
            self = .failed
        } else if after.preparation == nil, let current = after.current, current != before.current {
            self = .ready
        } else if before.update == nil, after.update != nil {
            self = .update
        } else {
            return nil
        }
    }
}

public enum Notice: Sendable {
    case message(Message, chat: ChatTitle, sender: PersonName?)
    case unsent(ChatTitle?)
    case invitation(RoomPass, MessageID, chat: ChatTitle, sender: PersonName)
    /// The caller is nil where it is the chat itself.
    case call(ChatTitle, caller: PersonName?, isMissed: Bool)
    case friendRequest(PersonName)
    case friendAccepted(PersonName)
    case roomLine(RoomLine, game: String)
    case comment(MomentComment, author: PersonName, isReply: Bool)
    case groupAdded(String, by: PersonName)
    case deviceRequest(String)
    case roomRequest(game: String)
    case security(SecurityNotice)
    case game(String, GameNotice)

    public var kind: NoticeKind {
        switch self {
        case .message: .message
        case .unsent: .unsent
        case .invitation: .invitation
        case .call: .call
        case .friendRequest: .friendRequest
        case .friendAccepted: .friendAccepted
        case .roomLine: .roomChat
        case .comment: .comment
        case .groupAdded: .groupAdded
        case .deviceRequest: .deviceRequest
        case .roomRequest: .roomRequest
        case .security: .security
        case .game: .game
        }
    }
}

public struct NoticeText: Hashable, Sendable {
    public var title: String
    public var subtitle: String?
    public var body: String

    public init(title: String, subtitle: String? = nil, body: String) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }
}

public typealias NoticeWording = @MainActor (Notice) -> NoticeText

@MainActor
public final class Notices {
    public var wording: NoticeWording?
    public var settle = Duration.milliseconds(600)
    /// Whether the app may ask to send notifications by itself; answers once the setup guide,
    /// which asks too, is off the screen.
    public var mayAsk: () async -> Bool = { true }

    private static let log = Log("notices")

    private let identity: IdentityModel
    private let library: LibraryModel
    let play: PlayModel
    private let services: AppServices
    private let keeper: PocketKeeper?
    private let bells: BellWays
    private let ringing: OwnRinging
    private(set) var calls: CallKeeper?
    private var asked: Set<PersonID> = []
    var momentOnScreen: MomentID?

    init(identity: IdentityModel, library: LibraryModel, play: PlayModel, bells: BellWays, ringing: OwnRinging, services: AppServices) {
        self.identity = identity
        self.library = library
        self.play = play
        self.services = services
        self.bells = bells
        self.ringing = ringing
        keeper = services.bell.map { PocketKeeper(place: $0, services: services) }
        calls = CallKeeper(
            services: services,
            name: { [weak self] in self?.callText($0, from: nil, isMissed: false)?.title ?? "" },
            rings: { [weak self] in await self?.isOn(.call) ?? false },
            tell: { [weak self] in await self?.postCall(in: $0, from: $1, isMissed: $2) },
            withdraw: { [notifier = services.system.notifier] in await notifier.withdraw($0.callThread) }
        )
    }

    /// The calls that ring in Potoo's own window, because the system doesn't ring for them.
    public var callsRinging: [RingingCall] { calls?.ringing ?? [] }

    public func decline(_ call: RingingCall) async -> Reason? {
        guard let burrow = identity.burrow else { return nil }
        return await attempt { try await burrow.calls.decline(call.scope, until: call.until) }
    }

    private var notifier: any Notifier { services.system.notifier }

    func follow() async {
        async let friends: Void = followBurrows()
        async let room: Void = followRoomChat()
        async let guests: Void = followRoomRequests()
        async let games: Void = followGames()
        _ = await (friends, room, guests, games)
    }

    /// The extension counted on its own while the app was away, for other players too.
    public func settleBadge() async {
        await keeper?.settleBadge(unread: identity.burrow?.conversations.list.unreadTotal ?? 0)
    }

    private func followBurrows() async {
        var following: Task<Void, Never>?
        for await _ in Observations({ self.identity.burrow.map(ObjectIdentifier.init) }) {
            let before = following
            before?.cancel()
            following = Task {
                if let burrow = self.identity.burrow { return await self.follow(burrow) }
                await before?.value
                await self.ringing.rest()
                await self.keeper?.clear()
                if self.services.voice != nil, !Task.isCancelled { await self.services.system.calls?.turnAway() }
            }
        }
        following?.cancel()
    }

    private func follow(_ burrow: Burrow) async {
        let events = burrow.events()
        let known = SecurityState(burrow)
        await withTaskGroup { group in
            group.addTask { await self.calls?.follow(burrow) }
            if await mayAsk() { _ = await notifier.askPermission() }
            group.addTask {
                for await event in events { await self.take(event, on: burrow) }
            }
            group.addTask { await self.followRead(on: burrow) }
            group.addTask { await self.followRequests(on: burrow) }
            group.addTask { await self.followDeviceRequests(on: burrow) }
            group.addTask { await self.followSecurity(on: burrow, since: known) }
            group.addTask { await self.bells.follow() }
            group.addTask { await self.ringing.follow(burrow) }
            if let keeper = self.keeper { group.addTask { await keeper.follow(burrow) } }
        }
    }

    private func take(_ event: BurrowEvent, on burrow: Burrow) async {
        switch event {
        case .messageReceived(let message, let isMuted, let isFromMe):
            guard !isMuted, !isFromMe, message.id.scope != .own else { return }
            if CallStart(message.content) != nil {
                _ = services.bell?.pocket.claim(message.id, for: services.player)
            } else {
                Task { await self.announce(message, on: burrow) }
            }
        case .friendRequestReceived(let introduction):
            let person = introduction.person
            asked.insert(person)
            await post(.friendRequest(burrow.friends.directory.name(of: person)), thread: Self.thread(of: person), link: AppRoute.friend(PersonRef(person)).url)
        case .friendAccepted(let person):
            guard asked.remove(person) == nil else { return }
            await post(.friendAccepted(burrow.friends.directory.name(of: person)), thread: Self.thread(of: person), link: AppRoute.chat(PersonRef(person)).url)
        case .commentReceived(let comment, let moment, let isMuted):
            guard !isMuted else { return }
            await announce(comment, on: moment, by: burrow)
        case .addedToGroup(let group, let person):
            await announceAdding(to: group, by: person, on: burrow)
        case .identityConflict(burrow.identity.me):
            await warnOfOwnIdentity()
        default:
            break
        }
    }

    private func announce(_ message: Message, on burrow: Burrow) async {
        try? await Task.sleep(for: settle)
        let isFirst = services.bell?.pocket.claim(message.id, for: services.player) ?? true
        let scope = message.id.scope
        let list = burrow.conversations.list
        guard isFirst, let summary = list.summaries[scope], summary.unread > 0, let route = AppRoute(chat: scope) else { return }
        let sender = burrow.friends.directory.name(of: message.sender)
        if let pass = message.content.invitation {
            await post(.invitation(pass, message.id, chat: list.title(of: scope), sender: sender), thread: scope.invitationThread, link: route.url, action: AppRoute.join(pass).url)
        } else if summary.last?.id == message.id {
            let shownSender: PersonName? = if case .group = scope { sender } else { nil }
            await post(.message(message, chat: list.title(of: scope), sender: shownSender), thread: scope.thread, link: route.url)
        }
    }

    /// Says that messages in `scopes` are still only on this device, in the one notification for that.
    func postUnsent(in scopes: Set<Scope>, after delay: Duration, on burrow: Burrow) async {
        let scope = scopes.count == 1 ? scopes.first : nil
        await post(.unsent(scope.map(burrow.conversations.list.title(of:))), thread: Self.unsentThread, link: scope.flatMap { AppRoute(chat: $0)?.url }, after: delay)
    }

    func withdrawUnsent() async {
        await notifier.withdraw(Self.unsentThread)
    }

    private func call(in scope: Scope, from caller: PersonID?, isMissed: Bool) -> Notice? {
        guard let burrow = identity.burrow else { return nil }
        let shown: PersonName? = if case .group = scope { caller.map(burrow.friends.directory.name(of:)) } else { nil }
        return .call(burrow.conversations.list.title(of: scope), caller: shown, isMissed: isMissed)
    }

    private func callText(_ scope: Scope, from caller: PersonID?, isMissed: Bool) -> NoticeText? {
        call(in: scope, from: caller, isMissed: isMissed).flatMap { wording?($0) }
    }

    private func postCall(in scope: Scope, from caller: PersonID?, isMissed: Bool) async {
        guard let notice = call(in: scope, from: caller, isMissed: isMissed) else { return }
        await post(notice, thread: scope.callThread, link: AppRoute(chat: scope)?.url)
    }

    private func followRead(on burrow: Burrow) async {
        var known: [Scope: Int] = [:]
        for await unread in Observations({ burrow.conversations.list.summaries.mapValues(\.unread) }) {
            for (scope, count) in unread where count == 0 && known[scope] != 0 {
                await notifier.withdraw(scope.thread)
                await notifier.withdraw(scope.invitationThread)
                await notifier.withdraw(scope.callThread)
            }
            known = unread
        }
    }

    private func followRequests(on burrow: Burrow) async {
        var received: Set<PersonID> = []
        for await people in Observations({ burrow.friends.directory.people.mapValues(\.relation) }) {
            let now = Set(people.filter { $0.value == .requestReceived }.keys)
            asked.formUnion(now)
            for person in received.subtracting(now) { await notifier.withdraw(Self.thread(of: person)) }
            received = now
        }
    }

    private func followRoomChat() async {
        var known: RoomChatState?
        for await chat in Observations({ self.play.chat.map(RoomChatState.init) }) {
            if let shown = known, shown.room != chat?.room || chat?.unread == 0 {
                await notifier.withdraw(Self.thread(of: shown.room))
            }
            let before = known?.room == chat?.room ? known?.unread ?? 0 : nil
            known = chat
            guard let chat, let before, chat.unread > before, let line = chat.latest, !line.isMine else { continue }
            try? await Task.sleep(for: settle)
            guard let now = play.chat, now.room == chat.room, now.unread > 0 else { continue }
            await post(.roomLine(line, game: play.now?.room?.gameName ?? ""), thread: Self.thread(of: chat.room), link: AppRoute.room(chat.room).url)
        }
    }

    private func followGames() async {
        var known: [TitleID: InstallState]?
        for await games in Observations({ self.library.games.map { GameStanding(title: $0.id, name: $0.name, install: $0.install) } }) {
            defer { known = Dictionary(games.map { ($0.title, $0.install) }) { first, _ in first } }
            guard let known else { continue }
            for game in games {
                guard let before = known[game.title], let change = GameNotice(from: before, to: game.install) else { continue }
                await post(.game(game.name, change), thread: "game-\(game.title.rawValue)", link: AppRoute.game(game.title).url)
            }
        }
    }

    func withdraw(_ thread: String) async {
        await notifier.withdraw(thread)
    }

    func post(_ notice: Notice, thread: String, link: URL?, action: URL? = nil, after delay: Duration = .zero) async {
        guard let wording, await isOn(notice.kind) else { return }
        let text = wording(notice)
        await notifier.post(AppNotification(thread: thread, kind: notice.kind, title: text.title, subtitle: text.subtitle, body: text.body, link: link, action: action, delay: delay))
        Self.log.note("posted kind=\(notice.kind.rawValue)")
        if let ring = notice.ring { await ringing.ring(for: ring) }
    }

    private func isOn(_ kind: NoticeKind) async -> Bool {
        guard kind.hasSwitch else { return true }
        return await services.settings.value(of: kind.setting, for: nil)?.value != .bool(false)
    }

    static let unsentThread = "not-sent"

    static func thread(of person: PersonID) -> String {
        "friend-\(person)"
    }

    static func thread(of room: RoomRef) -> String {
        "room-\(room.rawValue)"
    }
}

private struct GameStanding: Hashable, Sendable {
    var title: TitleID
    var name: String
    var install: InstallState
}

private struct RoomChatState: Hashable, Sendable {
    var room: RoomRef
    var unread: Int
    var latest: RoomLine?

    init(_ chat: RoomChatModel) {
        room = chat.room
        unread = chat.unread
        latest = chat.latest
    }
}

extension AppRoute {
    init?(chat scope: Scope) {
        switch scope {
        case .own: return nil
        case .pair(let person): self = .chat(PersonRef(person))
        case .group(let group): self = .groupChat(GroupRef(group))
        }
    }

    var conversation: Scope? {
        switch self {
        case .chat(let person): PersonID(person).map(Scope.pair)
        case .groupChat(let group): GroupID(group).map(Scope.group)
        default: nil
        }
    }

    var overlayPages: [InGameOverlayModel.Page] {
        switch self {
        case .room(let room): [.room(room)]
        case .friend: [.friends]
        default: conversation.map { [.friends, .chat($0)] } ?? []
        }
    }
}
