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
                    app.open(.play(owned.id))
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .environment(\.colorScheme, .dark)
                .accessibilityLabel(Text("Play \(owned.name)"))
            }
        }
        .padding(.leading, 14)
        .padding([.trailing, .bottom], 12)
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
    @State private var artwork = GameArtwork()

    var body: some View {
        let file = game?.banner ?? game?.cover
        Rectangle()
            .fill(title.tint.gradient)
            .overlay {
                if let image = artwork.image(for: file) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .blur(radius: game?.banner == nil ? 24 : 0, opaque: true)
                        .transition(.opacity)
                }
            }
            .clipped()
            .gameArtwork(file, into: $artwork)
            .accessibilityHidden(true)
    }
}
