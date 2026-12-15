import PotooAppModel
import PotooInterface
import SwiftUI

/// One of the player's games at the top of Home, as the App Store shows a featured app: its art
/// whole on top, then why it is here now and one button, on the card's own background.
struct FeatureCard: View {
    let feature: Feature
    let actions: GameActions
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                actions.showDetail(feature.game.id)
            } label: {
                FeatureArt(game: feature.game)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(feature.game.name))
            .accessibilityHint(Text("Shows details"))
            lockup
                .padding(16)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.fill.quaternary)
        .clipShape(shape)
        .contentShape(.contextMenuPreview, shape)
        .coverTransitionSource(feature.game.id)
        .contextMenu { GameMenu(game: feature.game, primary: actions) }
    }

    private var lockup: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(eyebrow)
                    .font(.footnote.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Text(feature.game.name)
                    .font(.title3.bold())
                    .lineLimit(2)
                reasonLine
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: perform) {
                Text(buttonTitle)
                    .fontWeight(.semibold)
                    .frame(minWidth: 44)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(Self.buttonSize)
        }
    }

    private static var buttonSize: ControlSize {
        #if os(macOS)
        .large
        #else
        .regular
        #endif
    }

    private var eyebrow: LocalizedStringKey {
        switch feature.reason {
        case .room: "Room Open"
        case .lastPlayed: "Continue Playing"
        case .updated: "New Version"
        case .added: "New on This Device"
        case .preparing: "Getting Ready"
        }
    }

    @ViewBuilder
    private var reasonLine: some View {
        switch feature.reason {
        case .room(let open):
            Text("\(open.host) is playing, \(open.room.players) of \(open.room.capacity) seats taken")
        case .lastPlayed(let date):
            Text("Played \(date, format: .relative(presentation: .named))")
        case .updated:
            Text("Starts with its new version next time")
        case .added, .preparing:
            GameStatus(game: feature.game)
        }
    }

    private var buttonTitle: LocalizedStringKey {
        switch feature.action {
        case .join: "Join"
        case .play: "Play"
        case .showDetail: "View"
        }
    }

    private func perform() {
        switch feature.action {
        case .join(let pass): app.open(.join(pass))
        case .play: actions.play(feature.game.id)
        case .showDetail: actions.showDetail(feature.game.id)
        }
    }
}

/// The top of a card, always 16:9: the game's wide art whole, or its cover over a blurred fill
/// of itself while it has none.
private struct FeatureArt: View {
    let game: Game
    @State private var banner: CGImage?

    var body: some View {
        Group {
            if game.banner == nil {
                CoverBackdrop(game: game)
                    .overlay {
                        GameCover(game: game)
                            .padding(20)
                            .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
                    }
            } else {
                Rectangle()
                    .fill(game.tint.gradient)
                    .overlay {
                        if let banner {
                            Image(decorative: banner, scale: 1)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .transition(.opacity)
                        }
                    }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipped()
        .contentShape(.rect)
        .animation(.default, value: banner == nil)
        .task(id: game.banner) { banner = await GameCover.load(game.banner) }
    }
}
