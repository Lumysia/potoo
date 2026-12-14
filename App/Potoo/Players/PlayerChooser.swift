import PotooAppModel
import PotooInterface
import SwiftUI

/// Who's playing, asked when the app opens on a device set to ask: every player as a large
/// picture with their name, like a console's user picker.
struct PlayerChooser: View {
    let players: PlayersModel

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                Text("Who’s Playing?")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 24)], spacing: 24) {
                    ForEach(players.players) { player in
                        AsyncButton {
                            await players.play(as: player.id)
                        } label: {
                            VStack(spacing: 10) {
                                PlayerAvatarView(avatar: player.avatar, size: 88)
                                Text(verbatim: player.name)
                                    .font(.headline)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: player.name))
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .busyScope()
    }
}
