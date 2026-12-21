import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct SavedMessagesRow: View {
    let chat: ChatListItem?

    var body: some View {
        ChatListRow(title: ChatTitle.saved.text, chat: chat) {
            SavedMessagesAvatar(size: 44)
        } subtitle: {
            if let chat, chat.last != nil {
                ChatPreview(chat: chat)
            } else {
                Text("Notes, photos and links for yourself, on all your devices.")
                    .lineLimit(2)
            }
        }
    }
}

struct SavedMessagesAvatar: View {
    let size: CGFloat
    @Environment(PlayersModel.self) private var players

    var body: some View {
        PlayerAvatarView(avatar: players.active?.avatar ?? PlayerAvatar(animal: PlayerAvatar.animals[0], color: PlayerAvatar.colors[0]), size: size)
            .clipShape(.circle)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: size * 0.2, weight: .bold))
                    .foregroundStyle(Theme.onFill)
                    .frame(width: size * 0.38, height: size * 0.38)
                    .background(.tint, in: .circle)
                    .overlay(Circle().stroke(.background, lineWidth: max(1.5, size * 0.04)))
                    .offset(x: size * 0.04, y: size * 0.04)
            }
            .accessibilityHidden(true)
    }
}
