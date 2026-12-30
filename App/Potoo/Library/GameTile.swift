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

    private static let narrowestRow: CGFloat = 300
    private static let rowColumnSpacing: CGFloat = 32
    static let rowColumns = [GridItem(.adaptive(minimum: narrowestRow), spacing: rowColumnSpacing, alignment: .top)]
    static let rowListSpacing: CGFloat = 22

    static func rowColumnCount(fitting width: CGFloat) -> Int {
        max(1, Int((width + rowColumnSpacing) / (narrowestRow + rowColumnSpacing)))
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
    let platform: String?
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
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            .coverTransitionSource(game.id)
            .coverShadow(isLifted: isHovered)
            .inputFocus(isSelected, .lift)
            .overlay(alignment: .bottomTrailing) {
                TileAction(isShown: showsAction) {
                    primary.primary(for: game)
                } label: {
                    Text(primary.mainAction(of: game).label)
                }
                .disabled(!primary.mainAction(of: game).isEnabled)
                .accessibilityLabel(primary.mainAction(of: game).description(of: game))
            }
            Button {
                primary.showDetail(game.id)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(game.name)
                        .font(.headline)
                        .lineLimit(2)
                    PlatformLabel(name: platform)
                    GameStatus(game: game)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.wholeArea)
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

/// Names a game's platform, where there are games of several.
struct PlatformLabel: View {
    let name: String?

    var body: some View {
        if let name {
            Text(verbatim: name)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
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
