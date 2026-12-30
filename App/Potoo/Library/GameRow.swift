import PotooAppModel
import PotooInterface
import SwiftUI

struct GameRow: View {
    let game: Game
    let platform: String?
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
                .buttonStyle(.plain)
                .accessibilityHidden(true)
                .frame(width: 62)
                .coverTransitionSource(game.id)
                .coverShadow()
                .inputFocus(isSelected, .lift)
                NavigationLink(value: LibraryDestination.game(game.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(game.name).font(.headline).lineLimit(3)
                        PlatformLabel(name: platform)
                        GameStatus(game: game)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.wholeArea)
                .accessibilityHint(Text("Shows details"))
            }
            Button {
                primary.primary(for: game)
            } label: {
                Text(primary.mainAction(of: game).label)
                    .fontWeight(.semibold)
                    .frame(minWidth: 48)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .secondaryButton()
            .buttonBorderShape(.capsule)
            .disabled(!primary.mainAction(of: game).isEnabled)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .accessibilityLabel(primary.mainAction(of: game).description(of: game))
        }
        .gameContextMenu(game, primary: primary)
    }
}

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
