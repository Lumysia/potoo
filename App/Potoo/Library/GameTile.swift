import PotooAppModel
import PotooInterface
import SwiftUI

/// How the Library lays its games out where there is width for more than one column: a Mac
/// window, an iPad. Tiles as wide as a cover reads well fill each row, so a bigger window shows
/// more games, not a wider gap beside one list.
enum LibraryGrid {
    private static let smallestTile: CGFloat = 150
    private static let largestTile: CGFloat = 210
    private static let columnSpacing: CGFloat = 22
    static let columns = [GridItem(.adaptive(minimum: smallestTile, maximum: largestTile), spacing: columnSpacing, alignment: .top)]
    static let rowSpacing: CGFloat = 26

    static func columnCount(fitting width: CGFloat) -> Int {
        max(1, Int((width + columnSpacing) / (smallestTile + columnSpacing)))
    }

    /// The page's side margin: the large title's own on an iPhone or iPad, a little more in a Mac
    /// window, whose title is part of the page.
    static var margin: CGFloat {
        #if os(macOS)
        28
        #else
        20
        #endif
    }

    /// As wide as a banner over the grid gets: a line of text, not a stripe across the window.
    static let bannerWidth: CGFloat = 520
}

/// A game in the Library's grid: its cover, with the next thing to do on it, then its name and
/// where it stands. The cover opens the game's page, as it does in the list.
struct GameTile: View {
    let game: Game
    let primary: GameActions
    var isSelected = false
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let ringGap: CGFloat = 3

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
            .shadow(color: .black.opacity(isHovered ? 0.22 : 0.1), radius: isHovered ? 12 : 5, y: isHovered ? 6 : 2)
            .updateBadge(for: game)
            .overlay {
                RoundedRectangle(cornerRadius: GameCover.defaultRadius + Self.ringGap, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(-Self.ringGap - 3)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                TileAction(isShown: showsAction) {
                    primary.primary(for: game)
                } label: {
                    Text(game.primaryLabel)
                }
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

/// The one thing to do with a tile, on glass in the corner of its picture. A Mac shows it under
/// the pointer; where there may be no pointer it is always there.
struct TileAction<Label: View>: View {
    let isShown: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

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
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
    }
}
