import PotooAppModel
import PotooInterface
import SwiftUI

struct GameCover: View {
    let game: Game
    static let defaultRadius: CGFloat = 16
    var cornerRadius: CGFloat = Self.defaultRadius

    @State private var artwork = GameArtwork()

    var body: some View {
        let image = artwork.image(for: game.cover)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(game.tint.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .transition(.opacity)
                } else if artwork.isMissing(game.cover) {
                    Text(monogram)
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.onFill.opacity(0.9))
                        .minimumScaleFactor(0.25)
                        .padding(cornerRadius)
                }
            }
            .clipShape(shape)
            .gameArtwork(game.cover, into: $artwork)
            .accessibilityHidden(true)
    }

    private var monogram: String {
        game.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }
}

struct CoverButton: View {
    let game: Game
    let primary: GameActions
    var body: some View {
        Button {
            primary.open(game)
        } label: {
            GameCover(game: game)
        }
        .buttonStyle(ArtworkPressStyle())
        .updateBadge(for: game, size: 22)
        .accessibilityLabel(game.primaryDescription)
        .accessibilityValue(game.hasUpdate ? Text("Update Available") : Text(""))
    }
}

/// How a game's art answers a press wherever it is a button: it gives a little and dims.
struct ArtworkPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.966 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .spring(duration: configuration.isPressed ? 0.16 : 0.32), value: configuration.isPressed)
    }
}

/// A game's cover where only its title is known (an invitation, a room): the library's cover when
/// the game is here, a controller glyph when it isn't.
struct TitleArtwork: View {
    let title: TitleID
    var cornerRadius: CGFloat = GameCover.defaultRadius
    @Environment(AppModel.self) private var app

    var body: some View {
        if let game = app.library.games.first(where: { $0.id == title }) {
            GameCover(game: game, cornerRadius: cornerRadius)
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.fill.secondary)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Image(systemName: "gamecontroller.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .accessibilityHidden(true)
        }
    }
}

/// A game's image (its cover unless another is given) stretched and blurred to fill a backdrop,
/// or its tint while it has none.
struct CoverBackdrop: View {
    let game: Game
    let file: URL?

    init(game: Game, file: URL? = nil) {
        self.game = game
        self.file = file ?? game.cover
    }

    @State private var artwork = GameArtwork()

    var body: some View {
        let image = artwork.image(for: file)
        Rectangle()
            .fill(game.tint.gradient)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 48, opaque: true)
                        .transition(.opacity)
                }
            }
            .clipped()
            .gameArtwork(file, into: $artwork)
            .accessibilityHidden(true)
    }
}

extension Game {
    var tint: Color { id.tint }
}

extension TitleID {
    var tint: Color {
        let hash = rawValue.unicodeScalars.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1.value)) &* 0x100_0000_01b3 }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.75)
    }
}
