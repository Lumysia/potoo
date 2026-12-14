import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct SavedMessagesRow: View {
    let chat: ChatListItem?
    @Environment(PlayersModel.self) private var players

    var body: some View {
        HStack(spacing: 12) {
            SavedMessagesAvatar(size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(ChatTitle.saved.text)
                    .font(.headline)
                if let last = chat?.last {
                    Text(last.preview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text("Notes, photos and links for yourself, on all your devices.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            RowTrailing(chat: chat)
        }
        .accessibilityElement(children: .combine)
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
                    .foregroundStyle(.white)
                    .frame(width: size * 0.38, height: size * 0.38)
                    .background(.tint, in: .circle)
                    .overlay(Circle().stroke(.background, lineWidth: max(1.5, size * 0.04)))
                    .offset(x: size * 0.04, y: size * 0.04)
            }
            .accessibilityHidden(true)
    }
}
