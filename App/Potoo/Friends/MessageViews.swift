import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

enum ChatDates {
    static func heading(for date: Date, now: Date = .now) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return day(of: date, now: now).map { "\($0) \(time)" } ?? time
    }

    static func brief(for date: Date, now: Date = .now) -> String {
        day(of: date, now: now) ?? date.formatted(date: .omitted, time: .shortened)
    }

    private static func day(of date: Date, now: Date, calendar: Calendar = .current) -> String? {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return nil
        case 1: return yesterday.string(from: date)
        case 2..<7: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(date: .numeric, time: .omitted)
        }
    }

    private static let yesterday: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter
    }()
}

struct TimestampHeading: View {
    let date: Date

    var body: some View {
        Text(verbatim: ChatDates.heading(for: date))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

struct MessageRow: View {
    let bubble: Bubble
    let view: ConversationView
    let friends: FriendsModel
    @Binding var mode: ComposerMode
    let showInfo: (MessageID) -> Void
    let forward: (Message) -> Void
    let open: (MediaViewing) -> Void
    var isNewest = false
    @Environment(AppModel.self) private var app
    @Environment(\.report) private var report
    @State private var confirmsDelete = false

    private var message: Message { bubble.message }
    private var sender: PersonName { view.senderName(of: message) }
    private var side: Alignment { bubble.isMine ? .trailing : .leading }
    private static let widest: CGFloat = 580

    var body: some View {
        if message.content == .retracted {
            UnsentLine(sender: bubble.isMine ? nil : sender)
                .controllerFocus(isDefault: isNewest)
                .contextChoices(ChoiceList(id: "message-\(message.id)", title: Text("Message"), choices: [deletion]))
                .question(isPresented: $confirmsDelete) { deleteQuestion }
        } else if CallStart(message.content) != nil {
            CallLine(caller: bubble.isMine ? nil : sender, date: message.sentAt)
                .controllerFocus(isDefault: isNewest)
                .contextChoices(ChoiceList(id: "message-\(message.id)", title: Text("Message"), choices: [deletion]))
                .question(isPresented: $confirmsDelete) { deleteQuestion }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if bubble.isMine {
                Spacer(minLength: 56)
            } else if case .group = view.scope {
                avatar
            }
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 2) {
                if bubble.showsSender { senderLabel }
                VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 2) {
                    if let quoted = message.replyTo { QuotedMessage(quoted: view.messages.first { $0.id == quoted }, view: view, isMine: bubble.isMine) }
                    content
                }
                .contextMenu { menu }
                .controllerOpens(choices, isDefault: isNewest, shape: .rounded(18))
                if bubble.showsStatus { StatusLine(message: message, friends: friends) { showInfo(message.id) } }
            }
            if !bubble.isMine { Spacer(minLength: 56) }
        }
        .frame(maxWidth: Self.widest, alignment: side)
        .frame(maxWidth: .infinity, alignment: side)
        .question(isPresented: $confirmsDelete) { deleteQuestion }
    }

    @ViewBuilder
    private var menu: some View {
        let sections = choiceSections
        ChoiceMenu(sections: [sections[0]])
        if MessageActions(message, me: me).hasAttachments, let files = friends.files(of: message) {
            ShareLink(items: files) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        ChoiceMenu(sections: [sections[1]])
    }

    private var choices: ChoiceList {
        ChoiceList(id: "message-\(message.id)", title: Text("Message"), sections: choiceSections)
    }

    private var choiceSections: [[Choice]] {
        let actions = MessageActions(message, me: me)
        var uses: [Choice] = []
        if actions.hasAttachments {
            uses.append(Choice(id: "view", title: Text("View"), systemImage: "photo") { open(MediaViewing(attachments: message.attachments, index: 0)) })
        }
        if actions.canReply {
            uses.append(Choice(id: "reply", title: Text("Reply"), systemImage: "arrowshape.turn.up.left") { mode = .reply(message) })
        }
        if let text = actions.copyText {
            uses.append(Choice(id: "copy", title: Text("Copy"), systemImage: "doc.on.doc") { Pasteboard.copy(text, sensitive: false) })
        }
        if actions.canEdit {
            uses.append(Choice(id: "edit", title: Text("Edit"), systemImage: "pencil") { mode = .edit(message) })
        }
        if hasInfo {
            uses.append(Choice(id: "info", title: Text("Info"), systemImage: "info.circle") { showInfo(message.id) })
        }
        if actions.canForward {
            uses.append(Choice(id: "forward", title: Text("Forward…"), systemImage: "arrowshape.turn.up.right") { forward(message) })
        }
        if actions.canSave {
            uses.append(Choice(id: "save", title: Text("Save to Saved Messages"), systemImage: "bookmark") { Task { await friends.forwardAndServe(message, to: .own) } })
        }
        var ends: [Choice] = []
        if actions.canUnsend {
            ends.append(Choice(id: "unsend", title: Text("Undo Send"), systemImage: "arrow.uturn.backward.circle", role: .destructive) { Task { await friends.unsend(message) } })
        }
        if let report, let item = ReportedItem(message, name: sender.text, me: me) { ends.append(.report(item, with: report)) }
        ends.append(deletion)
        return [uses, ends]
    }

    private var hasInfo: Bool {
        bubble.isMine && message.delivery != nil
    }

    private var me: PersonID {
        app.identity.burrow?.identity.me ?? message.sender
    }

    private var deletion: Choice {
        Choice(id: "delete", title: Text("Delete for Me"), systemImage: "trash", role: .destructive) { confirmsDelete = true }
    }

    private var deleteQuestion: ChoiceList {
        ChoiceList(id: "delete-\(message.id)", title: Text("Delete this message from your devices?"), choices: [
            Choice(id: "delete", title: Text("Delete for Me"), role: .destructive) { Task { await friends.deleteForMe(message) } },
        ], startsOnCancel: true)
    }

    private var senderPerson: Person? { app.identity.burrow?.friends.directory.person(message.sender) }

    @ViewBuilder
    private var senderLabel: some View {
        let name = Text(verbatim: sender.text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
        if senderPerson == nil {
            name
        } else {
            ProfileButton(person: PersonRef(message.sender)) { name }
                .buttonStyle(.wholeArea)
                .accessibilityHint(Text("Profile"))
        }
    }

    @ViewBuilder
    private var avatar: some View {
        if bubble.showsAvatar, let person = senderPerson {
            ProfileButton(person: PersonRef(person.id)) {
                PersonAvatarView(person: person, size: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(person.displayName), Profile"))
        } else if bubble.showsAvatar {
            PlayerAvatarView(avatar: .derived(of: message.sender), size: 28)
                .clipShape(.circle)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: 28, height: 28)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .app(let payload) = message.content, payload.kind.rawValue == RoomInvite.descriptor.name,
           let invite = try? RoomInvite.decoded(from: payload.bytes, version: payload.version) {
            InviteCard(invite: invite, isMine: bubble.isMine, hostIsOnline: senderPerson?.sharedPresence?.isOnline ?? true)
        } else if case .app(let payload) = message.content, payload.kind.rawValue == WorkshopEntry.descriptor.name,
                  let entry = try? WorkshopEntry.decoded(from: payload.bytes, version: payload.version) {
            ModCard(entry: entry, isMine: bubble.isMine)
        } else if message.attachments.isEmpty || message.text == nil {
            textContent(message.preview, hasMedia: false)
        } else {
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 4) {
                MediaGrid(attachments: message.attachments, store: friends.attachments) { open(MediaViewing(attachments: message.attachments, index: $0)) }
                if let text = message.text, !text.isEmpty { textContent(text, hasMedia: true) }
            }
        }
    }

    @ViewBuilder
    private func textContent(_ text: String, hasMedia: Bool) -> some View {
        let link = message.text == nil ? nil : MessageLinks.link(in: text)
        if let link, MessageLinks.isOnlyLink(text) {
            LinkPreviewView(url: link, burrow: friends.burrow) { bubbleText(text, tail: bubble.endsRun && !hasMedia) }
        } else {
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 4) {
                bubbleText(text, tail: bubble.endsRun && !hasMedia && link == nil)
                if let link { LinkPreviewView(url: link, burrow: friends.burrow) { EmptyView() } }
            }
        }
    }

    private func bubbleText(_ text: String, tail: Bool) -> some View {
        Text(verbatim: text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .padding(bubble.isMine ? .trailing : .leading, BubbleShape.tailWidth)
            .background(bubble.isMine ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary), in: BubbleShape(isMine: bubble.isMine, hasTail: tail))
            .foregroundStyle(bubble.isMine ? AnyShapeStyle(Theme.onFill) : AnyShapeStyle(.primary))
            #if os(macOS)
            .textSelection(.enabled)
            #endif
    }
}

private struct UnsentLine: View {
    let sender: PersonName?

    var body: some View {
        Group {
            if let name = sender?.ofOther {
                Text("\(name) unsent a message")
            } else {
                Text("You unsent a message")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

private struct CallLine: View {
    let caller: PersonName?
    let date: Date

    var body: some View {
        let time = date.formatted(date: .omitted, time: .shortened)
        Label {
            if let caller {
                Text("\(caller.text) started a call · \(time)")
            } else {
                Text("You started a call · \(time)")
            }
        } icon: {
            Image(systemName: "phone.fill")
        }
        .labelIconToTitleSpacing(4)
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

struct QuotedMessage: View {
    let quoted: Message?
    let view: ConversationView
    let isMine: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let quoted {
                if let name = view.senderName(of: quoted).ofOther {
                    Text(verbatim: name).font(.caption.weight(.semibold))
                }
                Text(verbatim: quoted.preview).font(.caption).lineLimit(2)
            } else {
                Text("Earlier message").font(.caption)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.fill.tertiary, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct StatusLine: View {
    let message: Message
    let friends: FriendsModel
    let show: () -> Void
    @State private var now = Date()

    var body: some View {
        if let status = ShownStatus(message, directory: friends.burrow.friends.directory, isOffline: friends.isOffline, now: now) {
            StatusButton(status: status, show: show)
                .task(id: message.id) {
                    now = Date()
                    try? await Task.sleep(for: .seconds(max(0, ShownStatus.patience - now.timeIntervalSince(message.sentAt))))
                    now = Date()
                }
        }
    }
}

private struct StatusButton: View {
    let status: ShownStatus
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            label
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
        .buttonStyle(.wholeArea)
        .controllerFocus(shape: .capsule, action: show)
        .contextMenu {
            Button("Info", systemImage: "info.circle", action: show)
        }
        .accessibilityHint(Text("Info"))
    }

    @ViewBuilder
    private var label: some View {
        switch status {
        case .sending: Text("Sending")
        case .unsent(.internet): Text("Sends when you’re back online")
        case .unsent(.person(let name)): Text("Sends when \(name.text) is online")
        case .unsent(.group): Text("Sends when someone in the group is online")
        case .unsent(.nextTry): Text("Not sent yet, still trying")
        case .held(.person(let name)): Text("Sent, arrives when \(name.text) is online")
        case .held(.group): Text("Sent, arrives when the others are online")
        case .held(.internet), .held(.nextTry): Text("Sent, on its way")
        case .delivered: Text("Delivered")
        case .read: Text("Read")
        case .readBy(let count): Text("Read by \(count)")
        case .readByEveryone: Text("Read by Everyone")
        }
    }
}

struct InviteCard: View {
    let invite: RoomInvite
    let isMine: Bool
    var hostIsOnline = true
    @Environment(AppModel.self) private var app
    @State private var problem: Reason?
    @State private var now = Date()

    private static let widest: CGFloat = 360
    private static let corner: CGFloat = 22

    private var play: PlayModel { app.play }
    private var owned: Game? { app.library.games.first { $0.id == invite.pass.title } }

    private var standing: InviteStanding {
        InviteStanding(invite, hostIsOnline: isMine || hostIsOnline, tried: isMine ? nil : play.missedRooms[invite.pass.room], now: now)
    }

    private var isOver: Bool {
        if case .over = standing { true } else { false }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        GameHeroArt(game: owned, title: invite.pass.title)
            .aspectRatio(16 / 9, contentMode: .fit)
            .saturation(isOver ? 0 : 1)
            .overlay(alignment: .bottom) {
                caption
                    .padding(.top, 10)
                    .background(.regularMaterial)
                    .environment(\.colorScheme, .dark)
            }
            .clipShape(shape)
            .contentShape(shape)
            .frame(maxWidth: Self.widest)
            .task { await play.refreshHostedRoom() }
            .task(id: invite.expires) {
                let left = invite.expires.timeIntervalSinceNow
                guard left > 0 else { return }
                try? await Task.sleep(for: .seconds(left))
                now = Date()
            }
            .failureAlert($problem)
    }

    private var caption: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: invite.pass.gameName)
                    .font(.title3.bold())
                    .lineLimit(2)
                    .foregroundStyle(isOver ? .secondary : .primary)
                status
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            action
                .buttonBorderShape(.capsule)
                .controllerFocus(shape: .capsule)
        }
        .padding(.leading, 14)
        .padding([.trailing, .bottom], 12)
    }

    @ViewBuilder
    private var status: some View {
        switch standing {
        case .open(let players, let capacity): Text("Invitation to play · \(players) of \(capacity) players")
        case .over(let reason): Text(reason.message)
        case .unreachable: Text(Reason.roomUnreachable.message)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch standing {
        case .open where !isMine:
            AsyncButton("Join") { problem = await play.join(invite.pass) }
                .buttonStyle(.glassProminent)
        case .open where play.hostedRoom?.id == invite.pass.room:
            AsyncButton("Show Room") { await play.showRoom(invite.pass.room) }
                .buttonStyle(.glass)
        case .unreachable where !isMine:
            AsyncButton("Try Again") { problem = await play.join(invite.pass) }
                .buttonStyle(.glass)
        default:
            EmptyView()
        }
    }
}
