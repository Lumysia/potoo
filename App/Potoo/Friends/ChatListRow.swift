import BurrowCore
import PotooAppModel
import SwiftUI

/// One row of the chat list, laid out as Messages lays its rows: the name with the time of the
/// last message on its first line, what was said underneath with the unread count or a muted
/// bell at its end, and the picture beside both. Every kind of chat is drawn by this one row, so
/// they line up and a long name is cut, never wrapped.
struct ChatListRow<Avatar: View, Subtitle: View, Accessory: View>: View {
    let title: String
    let chat: ChatListItem?
    @ViewBuilder let avatar: Avatar
    @ViewBuilder let subtitle: Subtitle
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let last = chat?.last {
                        Text(verbatim: ChatDates.brief(for: last.sentAt))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }
                }
                HStack(alignment: .top, spacing: 8) {
                    subtitle
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    UnreadMark(chat: chat)
                }
            }
            accessory
        }
        .accessibilityElement(children: .combine)
    }
}

extension ChatListRow where Accessory == EmptyView {
    init(title: String, chat: ChatListItem?, @ViewBuilder avatar: () -> Avatar, @ViewBuilder subtitle: () -> Subtitle) {
        self.init(title: title, chat: chat, avatar: avatar, subtitle: subtitle) { EmptyView() }
    }
}

/// How many messages wait in a chat, grey while it is muted, or a bell when a muted chat has none.
private struct UnreadMark: View {
    let chat: ChatListItem?

    var body: some View {
        if let chat, chat.unread > 0 {
            Text(chat.unread, format: .number)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.onFill)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(chat.isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint), in: .capsule)
        } else if chat?.isMuted == true {
            Image(systemName: "bell.slash.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Muted"))
        }
    }
}

/// What the second line of a chat says: the last message, with who said it in a group.
struct ChatPreview: View {
    let chat: ChatListItem

    var body: some View {
        if let last = chat.last {
            Group {
                if case .friend(let name) = chat.lastSender {
                    Text(verbatim: "\(name): \(last.preview)")
                } else {
                    Text(verbatim: last.preview)
                }
            }
            .lineLimit(2)
        }
    }
}
