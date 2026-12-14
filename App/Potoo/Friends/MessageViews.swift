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
            bubbleText(message.preview)
        } else {
            VStack(alignment: bubble.isMine ? .trailing : .leading, spacing: 4) {
                MediaGrid(attachments: message.attachments) { open(MediaViewing(attachments: message.attachments, index: $0)) }
                if let text = message.text, !text.isEmpty { bubbleText(text) }
            }
        }
    }

    private func bubbleText(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(bubble.isMine ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary), in: shape)
            .foregroundStyle(bubble.isMine ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            #if os(macOS)
            .textSelection(.enabled)
            #endif
    }

    private var shape: UnevenRoundedRectangle {
        let round: CGFloat = 18
        let tight: CGFloat = 5
        let top = bubble.startsRun ? round : tight
        if bubble.isMine {
            return UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: round, bottomTrailingRadius: tight, topTrailingRadius: top)
        }
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: tight, bottomTrailingRadius: round, topTrailingRadius: round)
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
