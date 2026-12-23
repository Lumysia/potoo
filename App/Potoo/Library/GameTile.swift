import PotooAppModel
import PotooInterface
import SwiftUI

enum LibraryGrid {
    private static let smallestTile: CGFloat = 150
    private static let largestTile: CGFloat = 210
    private static let columnSpacing: CGFloat = 22
    static let columns = [GridItem(.adaptive(minimum: smallestTile, maximum: largestTile), spacing: columnSpacing, alignment: .top)]
    static let rowSpacing: CGFloat = 26

    static func columnCount(fitting width: CGFloat) -> Int {
        max(1, Int((width + columnSpacing) / (smallestTile + columnSpacing)))
    }

    static var margin: CGFloat {
        #if os(macOS)
        28
        #else
        20
        #endif
    }
}

struct GameTile: View {
    let game: Game
    let primary: GameActions
    var isSelected = false
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                primary.showDetail(game.id)
            } label: {
                GameCover(game: game)
            }
            .buttonStyle(ArtworkPressStyle())
            .accessibilityHidden(true)
            .coverTransitionSource(game.id)
            .shadow(color: Theme.shadow.opacity(isHovered ? 0.22 : 0.1), radius: isHovered ? 12 : 5, y: isHovered ? 6 : 2)
            .updateBadge(for: game)
            .inputFocus(isSelected, .lift)
            .overlay(alignment: .bottomTrailing) {
                TileAction(isShown: showsAction) {
                    primary.primary(for: game)
                } label: {
                    Text(game.primaryLabel)
                }
                .disabled(!game.mainAction.isEnabled)
                .accessibilityLabel(game.primaryDescription)
            }
            Button {
                primary.showDetail(game.id)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(game.name)
                        .font(.headline)
                        .lineLimit(2)
                    GameStatus(game: game)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows details"))
        }
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: isHovered)
        .gameContextMenu(game, primary: primary)
    }

    private var showsAction: Bool {
        #if os(macOS)
        isHovered
        #else
        true
        #endif
    }
}

struct TileAction<Label: View>: View {
    let isShown: Bool
    let action: () -> Void
    @ViewBuilder let label: Label
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        Button(action: action) {
            label
                .fontWeight(.semibold)
                .fixedSize()
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .padding(8)
        .opacity(isShown || voiceOver ? 1 : 0)
        .allowsHitTesting(isShown || voiceOver)
    }
}
