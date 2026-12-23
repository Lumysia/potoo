import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct GameHero: View {
    let game: MomentGame
    let author: BurrowCore.PersonID
    let model: MomentsModel
    @Environment(AppModel.self) private var app
    @State private var width: CGFloat = 0

    private var owned: Game? { app.library.games.first { $0.id == game.title } }
    private var players: [BurrowCore.PersonID] { model.players(of: game, postedBy: author) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ActivityStyle.mediaRadius, style: .continuous)
        GameHeroArt(game: owned, title: game.title)
            .aspectRatio(width > ActivityStyle.wideHero ? 2 : 16 / 9, contentMode: .fit)
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: Theme.scrim.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottom) { caption }
            .clipShape(shape)
            .contentShape(shape)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .accessibilityElement(children: .combine)
    }

    private var caption: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                FacePile(people: [author] + players, model: model)
                    .padding(.bottom, 8)
                Text(kicker)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.onFill.opacity(0.85))
                Text(game.gameName)
                    .font(.title2.bold())
                    .foregroundStyle(Theme.onFill)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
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
                .environment(\.colorScheme, .dark)
                .accessibilityLabel(Text("Play \(owned.name)"))
                .controllerFocus(shape: .capsule) { play(owned) }
            }
        }
        .padding(.leading, 14)
        .padding([.trailing, .bottom], 12)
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

private struct GameHeroArt: View {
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
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(12)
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
