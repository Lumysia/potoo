import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

/// The time above a stretch of messages: the time alone today, then Yesterday, the weekday for
/// the past week and the date after that, as Messages writes it.
struct TimestampHeading: View {
    let date: Date

    var body: some View {
        Text(verbatim: Self.text(for: date))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private static func text(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let time = date.formatted(date: .omitted, time: .shortened)
        switch days {
        case ...0: return time
        case 1: return "\(yesterday.string(from: date)) \(time)"
        case 2..<7: return "\(date.formatted(.dateTime.weekday(.wide))) \(time)"
        default: return "\(date.formatted(date: .abbreviated, time: .omitted)) \(time)"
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

struct MessageRow: View {
    let bubble: Bubble
    let view: ConversationView
    let open: (MediaViewing) -> Void
    @Environment(AppModel.self) private var app

    private var message: Message { bubble.message }
    private var sender: PersonName { view.senderName(of: message) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if bubble.isMine {
                Spacer(minLength: 56)
            } else if case .group = view.scope {
                avatar
            }
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 2) {
                if bubble.showsSender, case .friend(let name) = sender {
                    Text(verbatim: name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
                content
                if bubble.showsStatus, let status = message.status {
                    StatusText(status: status)
                        .padding(.horizontal, 4)
                }
            }
            if !bubble.isMine { Spacer(minLength: 56) }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        if bubble.showsAvatar, let person = app.identity.burrow?.friends.directory.person(message.sender) {
            PersonAvatarView(person: person, size: 28)
        } else {
            Color.clear.frame(width: 28, height: 28)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .app(let payload) = message.content, payload.kind.rawValue == RoomInvite.descriptor.name,
           let invite = try? RoomInvite.decoded(from: payload.bytes, version: payload.version) {
            InviteCard(invite: invite, play: app.play)
        } else if message.attachments.isEmpty || message.text == nil {
            textContent(message.preview, hasMedia: false)
        } else {
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 4) {
                MediaGrid(attachments: message.attachments) { open(MediaViewing(attachments: message.attachments, index: $0)) }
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
            .foregroundStyle(bubble.isMine ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            #if os(macOS)
            .textSelection(.enabled)
            #endif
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

struct InviteCard: View {
    let invite: RoomInvite
    let play: PlayModel
    @State private var problem: Reason?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(invite.pass.gameName, systemImage: "gamecontroller.fill")
                .font(.headline)
            Text("Invitation to play, until \(invite.expires, format: .dateTime.hour().minute())")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            AsyncButton("Join") { problem = await play.join(invite.pass) }
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.fill.tertiary, in: .rect(cornerRadius: 18))
        .failureAlert($problem)
    }
}
