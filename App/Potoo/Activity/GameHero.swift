import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct GameHero: View {
    let game: MomentGame
    let author: PersonID
    let model: MomentsModel
    @Environment(AppModel.self) private var app
    @State private var width: CGFloat = 0

    private var owned: Game? { app.library.games.first { $0.id == game.title } }
    private var players: [PersonID] { model.players(of: game, postedBy: author) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ActivityStyle.mediaRadius, style: .continuous)
        GameHeroArt(game: owned, title: game.title)
            .aspectRatio(width > ActivityStyle.wideHero ? 2 : 16 / 9, contentMode: .fit)
            .overlay(alignment: .bottom) { caption }
            .clipShape(shape)
            .contentShape(shape)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .accessibilityElement(children: .combine)
    }

    private var caption: some View {
        HStack(alignment: .bottom, spacing: 10) {
            HStack(spacing: 8) {
                GameBadge(title: game.title, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(game.gameName)
                        .font(.subheadline.weight(.semibold))
                    Text(kicker)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            .padding(.leading, 4)
            .padding(.trailing, 14)
            .padding(.vertical, 4)
            .glassEffect(.regular, in: .capsule)
            Spacer(minLength: 8)
            if let owned {
                Button {
                    play(owned)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .accessibilityLabel(Text("Play \(owned.name)"))
                .controllerFocus(shape: .capsule) { play(owned) }
            }
        }
        .padding(10)
    }

    private func play(_ game: Game) {
        app.open(.play(game.id))
    }

    private var kicker: LocalizedStringKey {
        players.isEmpty ? "Played · \(played)" : "Played Together · \(played)"
    }

    private var played: String {
        game.played.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

struct GameHeroArt: View {
    let game: Game?
    let title: TitleID
    @Environment(AppModel.self) private var app
    @State private var artwork = GameArtwork()
    @State private var shopBanner: URL?
    @State private var isLookingUp = true

    private var isWide: Bool { game?.banner != nil || shopBanner != nil }
    private var file: URL? { game?.banner ?? shopBanner ?? (isLookingUp ? nil : game?.cover) }

    var body: some View {
        Rectangle()
            .fill(title.tint.gradient)
            .overlay {
                if let image = artwork.image(for: file) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .blur(radius: isWide ? 0 : 24, opaque: true)
                        .transition(.opacity)
                } else if isLookingUp, game?.banner == nil {
                    ProgressView()
                        .tint(Theme.onFill)
                }
            }
            .clipped()
            .animation(.easeOut(duration: 0.25), value: artwork.image(for: file) != nil)
            .gameArtwork(file, into: $artwork)
            .task(id: title) {
                guard game?.banner == nil else { return }
                isLookingUp = true
                let found = await app.services.covers.shopBanner(of: title)
                guard !Task.isCancelled else { return }
                shopBanner = found
                isLookingUp = false
            }
            .accessibilityHidden(true)
    }
}
