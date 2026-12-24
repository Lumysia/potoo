import BurrowCore
import PotooAppModel
import SwiftUI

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
                .background(chat.isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.unread), in: .capsule)
        } else if chat?.isMuted == true {
            Image(systemName: "bell.slash.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Muted"))
        }
    }
}

struct ChatPreview: View {
    let chat: ChatListItem

    var body: some View {
        if let last = chat.last {
            Group {
                if case .friend(let name) = chat.lastSender {
                    Text("\(name): \(last.preview)")
                } else {
                    Text(verbatim: last.preview)
                }
            }
            .lineLimit(2)
        }
    }
}
