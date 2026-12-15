import ImageIO
import PotooAppModel
import PotooInterface
import SwiftUI

struct GameCard: View {
    let game: Game
    let primary: GameActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverButton(game: game, primary: primary)
            VStack(alignment: .leading, spacing: 2) {
                TitleLink(game: game, font: .headline)
                GameStatus(game: game)
            }
        }
        .contextMenu { GameMenu(game: game, primary: primary) }
    }
}

struct GameActions {
    var play: (TitleID) -> Void
    var install: (TitleID) -> Void
    var showDetail: (TitleID) -> Void

    func primary(for game: Game) {
        if game.install.launch.isAvailable {
            play(game.id)
        } else if !game.isInstalled, game.install.preparation == nil {
            install(game.id)
        } else {
            showDetail(game.id)
        }
    }
}

struct CoverButton: View {
    let game: Game
    let primary: GameActions
    var showsBadge = true

    var body: some View {
        Button {
            primary.primary(for: game)
        } label: {
            GameCover(game: game)
                .overlay(alignment: .bottomTrailing) {
                    if showsBadge, let badge {
                        Image(systemName: badge)
                            .font(.title3.weight(.semibold))
                            .padding(10)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .padding(8)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var badge: String? {
        if game.install.launch.isAvailable { return "play.fill" }
        if !game.isInstalled, game.install.preparation == nil { return "arrow.down" }
        return nil
    }

    private var accessibilityLabel: Text {
        if game.install.launch.isAvailable { return Text("Play \(game.name)") }
        if !game.isInstalled, game.install.preparation == nil { return Text("Install \(game.name)") }
        return Text(game.name)
    }
}

private struct TitleLink: View {
    let game: Game
    let font: Font

    var body: some View {
        NavigationLink(value: LibraryDestination.game(game.id)) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(game.name)
                    .font(font)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Shows details"))
    }
}

struct GameMenu: View {
    let game: Game
    let primary: GameActions

    var body: some View {
        if game.install.launch.isAvailable {
            Button("Play", systemImage: "play.fill") { primary.play(game.id) }
        } else if !game.isInstalled, game.install.preparation == nil {
            Button("Install", systemImage: "arrow.down") { primary.install(game.id) }
        }
        Button("Show Details", systemImage: "info.circle") { primary.showDetail(game.id) }
    }
}

struct GameCover: View {
    let game: Game
    var cornerRadius: CGFloat = 16

    @State private var image: CGImage?

    var body: some View {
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
                } else {
                    Text(monogram)
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9))
                        .minimumScaleFactor(0.25)
                        .padding(cornerRadius)
                }
            }
            .clipShape(shape)
            .animation(.default, value: image == nil)
            .task(id: game.cover) { image = await Self.load(game.cover) }
            .accessibilityHidden(true)
    }

    @concurrent
    nonisolated static func load(_ file: URL?) async -> CGImage? {
        guard let file, let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private var monogram: String {
        game.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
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

    @State private var image: CGImage?

    var body: some View {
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
            .animation(.default, value: image == nil)
            .task(id: file) { image = await GameCover.load(file) }
            .accessibilityHidden(true)
    }
}

extension Game {
    /// A colour of the game's own, taken from its title id, for while it has no cover.
    var tint: Color {
        let hash = id.rawValue.unicodeScalars.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1.value)) &* 0x100_0000_01b3 }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.75)
    }
}

/// Where a game stands. The game's own page leaves out what its Details already say (when it was last played) and the ready state its Play button shows.
struct GameStatus: View {
    let game: Game
    var isHeader = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let preparation = game.install.preparation {
                    PreparationSummary(preparation: preparation)
                } else if !game.isInstalled {
                    Text("Not on This Device")
                } else if game.install.blocked != nil {
                    Text("Can’t Play on This Device")
                } else if !isHeader, let lastPlayed = game.lastPlayed {
                    Text("Played \(lastPlayed, format: .relative(presentation: .named))")
                } else if !isHeader {
                    Text("Ready to Play")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            if let fraction = game.install.preparation?.fraction {
                ProgressView(value: fraction)
            }
        }
    }
}
