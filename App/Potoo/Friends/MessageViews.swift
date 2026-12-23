import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

/// How chats write when something was sent, as Messages does: the time alone today, then
/// Yesterday, the weekday for the past week and the date after that.
enum ChatDates {
    /// Above a stretch of messages: the day, unless it is today, and the time.
    static func heading(for date: Date, now: Date = .now) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return day(of: date, now: now).map { "\($0) \(time)" } ?? time
    }

    /// Beside a chat in the list: the time today, the day before that.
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
    let open: (MediaViewing) -> Void
    /// Whether this is the chat's newest message, where a controller's focus starts.
    var isNewest = false
    @Environment(AppModel.self) private var app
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
                if bubble.showsSender, case .friend(let name) = sender {
                    ProfileButton(person: PotooInterface.PersonID(message.sender.description)) {
                        Text(verbatim: name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Profile"))
                }
                VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 2) {
                    if let quoted = message.replyTo { QuotedMessage(quoted: view.messages.first { $0.id == quoted }, view: view, isMine: bubble.isMine) }
                    content
                }
                .contextMenu { menu }
                .controllerOpens(choices, isDefault: isNewest, shape: .rounded(18))
                if bubble.showsStatus, let status = message.status {
                    StatusText(status: status)
                        .padding(.horizontal, 4)
                }
            }
            if !bubble.isMine { Spacer(minLength: 56) }
        }
        .frame(maxWidth: Self.widest, alignment: side)
        .frame(maxWidth: .infinity, alignment: side)
        .question(isPresented: $confirmsDelete) { deleteQuestion }
    }

    /// The context menu: the choices a controller's panel offers too, with Share between them,
    /// which only the menu can hold.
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

    /// What can be done with the message, then what takes it back or away.
    private var choiceSections: [[Choice]] {
        let actions = MessageActions(message, me: me)
        var uses: [Choice] = []
        if !message.attachments.isEmpty {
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
        if actions.canSave {
            uses.append(Choice(id: "save", title: Text("Save to Saved Messages"), systemImage: "bookmark") { Task { await friends.saveToSavedMessages(message) } })
        }
        var ends: [Choice] = []
        if actions.canUnsend {
            ends.append(Choice(id: "unsend", title: Text("Undo Send"), systemImage: "arrow.uturn.backward.circle", role: .destructive) { Task { await friends.unsend(message) } })
        }
        ends.append(deletion)
        return [uses, ends]
    }

    private var me: BurrowCore.PersonID {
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

    @ViewBuilder
    private var avatar: some View {
        if bubble.showsAvatar, let person = app.identity.burrow?.friends.directory.person(message.sender) {
            ProfileButton(person: PotooInterface.PersonID(person.id.description)) {
                PersonAvatarView(person: person, size: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(person.displayName), Profile"))
        } else {
            Color.clear.frame(width: 28, height: 28)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .app(let payload) = message.content, payload.kind.rawValue == RoomInvite.descriptor.name,
           let invite = try? RoomInvite.decoded(from: payload.bytes, version: payload.version) {
            InviteCard(invite: invite, isMine: bubble.isMine, hostIsOnline: app.identity.burrow?.friends.directory.person(message.sender)?.presence.isOnline ?? true)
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
            LinkPreviewView(url: link) { bubbleText(text, tail: bubble.endsRun && !hasMedia) }
        } else {
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 4) {
                bubbleText(text, tail: bubble.endsRun && !hasMedia && link == nil)
                if let link { LinkPreviewView(url: link) { EmptyView() } }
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

/// A withdrawn message, written the way Messages writes it: a quiet line, not a bubble.
private struct UnsentLine: View {
    let sender: PersonName?

    var body: some View {
        Group {
            if case .friend(let name)? = sender {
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

/// The message a reply answers, small and quiet above the reply, as Messages shows it.
struct QuotedMessage: View {
    let quoted: Message?
    let view: ConversationView
    let isMine: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let quoted {
                if case .friend(let name) = view.senderName(of: quoted) {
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

private struct StatusText: View {
    let status: MessageStatus

    var body: some View {
        Group {
            switch status {
            case .sending: Text("Sending")
            case .held: Text("Held for Delivery")
            case .delivered: Text("Delivered")
            case .read: Text("Read")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// An invitation to a room as a card in a chat: the game's own picture and name, how the room
/// stands, and the one thing its reader can do. A friend joins while there is room; the sender,
/// on the device that hosts the room, is shown the room, since nobody joins their own. Once
/// there is nothing to join the card goes quiet: grey, one line saying why, no button.
struct InviteCard: View {
    let invite: RoomInvite
    let isMine: Bool
    /// Whether the friend who sent it is online. A room is gone with its host, so for a host
    /// who isn't, the card says closed without waiting for a message that host can't send.
    var hostIsOnline = true
    @Environment(AppModel.self) private var app
    @State private var problem: Reason?
    @State private var now = Date()

    private static let artworkSide: CGFloat = 44
    private static let artworkCorner: CGFloat = 10

    private var play: PlayModel { app.play }

    private var standing: InviteStanding {
        InviteStanding(invite, hostIsOnline: isMine || hostIsOnline, tried: isMine ? nil : play.missedRooms[invite.pass.room], now: now)
    }

    private var isOver: Bool {
        if case .over = standing { true } else { false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                TitleArtwork(title: invite.pass.title, cornerRadius: Self.artworkCorner)
                    .frame(width: Self.artworkSide, height: Self.artworkSide)
                    .saturation(isOver ? 0 : 1)
                    .opacity(isOver ? 0.6 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: invite.pass.gameName)
                        .font(.headline)
                        .foregroundStyle(isOver ? .secondary : .primary)
                    status
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            action
                .buttonBorderShape(.capsule)
                .controllerFocus(shape: .capsule)
        }
        .padding(12)
        .background(.fill.tertiary, in: .rect(cornerRadius: 18))
        .task { await play.refreshHostedRoom() }
        .task(id: invite.expires) {
            let left = invite.expires.timeIntervalSinceNow
            guard left > 0 else { return }
            try? await Task.sleep(for: .seconds(left))
            now = Date()
        }
        .failureAlert($problem)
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
