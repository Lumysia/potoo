import PotooAppModel
import PotooInterface
import SwiftUI

/// A game in the Library's list: its cover, name and where it stands, and one button for what
/// to do with it next.
struct GameRow: View {
    let game: Game
    let primary: GameActions
    var isSelected = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                Button {
                    primary.showDetail(game.id)
                } label: {
                    GameCover(game: game)
                }
                .buttonStyle(ArtworkPressStyle())
                .accessibilityHidden(true)
                .frame(width: 62)
                .coverTransitionSource(game.id)
                .updateBadge(for: game, size: 20)
                .inputFocus(isSelected, .lift)
                NavigationLink(value: LibraryDestination.game(game.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(game.name).font(.headline).lineLimit(3)
                        GameStatus(game: game)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Shows details"))
            }
            Button {
                primary.primary(for: game)
            } label: {
                Text(game.primaryLabel)
                    .fontWeight(.semibold)
                    .frame(minWidth: 48)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(!game.mainAction.isEnabled)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .accessibilityLabel(game.primaryDescription)
        }
        .gameContextMenu(game, primary: primary)
    }
}

/// Where a game stands. The game's own page leaves out what its Details already say (when it was last played), the ready state its Play button shows and the update's size, which it says beside Update.
struct GameStatus: View {
    let game: Game
    var isHeader = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if game.install.preparation != nil {
                    LivePreparation(game: game) { PreparationSummary(preparation: $0) }
                } else if !game.isInstalled {
                    Text("Not on This Device")
                } else if game.install.blocked != nil {
                    Text("Can’t Play on This Device")
                } else if let update = game.install.update {
                    if !isHeader, let estimate = update.estimate {
                        Text("Update Available · \(estimate.download, format: .byteCount(style: .file))")
                    } else {
                        Text("Update Available")
                    }
                } else if !isHeader, let lastPlayed = game.lastPlayed {
                    Text("Played \(lastPlayed, format: .relative(presentation: .named))")
                } else if !isHeader {
                    Text("Ready to Play")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            LivePreparation(game: game) { PreparationProgress(preparation: $0) }
        }
    }
}
