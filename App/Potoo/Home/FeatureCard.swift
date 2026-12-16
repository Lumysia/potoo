import PotooAppModel
import PotooInterface
import SwiftUI

/// Home's lead: the player's games as a row of banners, the chosen one in the middle with its
/// neighbours turned away at either side, and under it the game's name, what is new with it and
/// what to do next. The banner takes what the page can give it: most of the width on a narrow
/// screen, and on a short one (a phone on its side) everything the height leaves once the name
/// and the buttons have moved onto one line.
struct FeatureCarousel: View {
    let features: [Feature]
    let index: Int
    @Binding var selection: TitleID?
    let actions: GameActions
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var target: TitleID?
    @Namespace private var viewport

    static func isShort(_ size: CGSize) -> Bool { size.height < 440 }

    private var isShort: Bool { Self.isShort(size) && !typeSize.isAccessibilitySize }

    private var artWidth: CGFloat {
        let height = isShort ? size.height - 88 : size.height * 0.44
        return max(160, min(size.width * (size.width < 600 ? 0.78 : 0.62), height * FeatureArt.aspectRatio, 720))
    }

    var body: some View {
        let width = artWidth
        let step = width * (reduceMotion ? 1.04 : 0.74)
        VStack(spacing: isShort ? 10 : 18) {
            ScrollView(.horizontal) {
                HStack(spacing: step - width) {
                    ForEach(Array(features.enumerated()), id: \.element.id) { position, feature in
                        artwork(feature, at: position, width: width, step: step)
                            .zIndex(-Double(abs(position - index)))
                    }
                }
                .scrollTargetLayout()
            }
            .safeAreaPadding(.horizontal, max(0, (size.width - width) / 2))
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
            .scrollPosition(id: $target, anchor: .center)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Int.self) { geometry in
                Int(((geometry.contentOffset.x + geometry.contentInsets.leading) / step).rounded())
            } action: { _, position in
                guard features.indices.contains(position) else { return }
                selection = features[position].id
            }
            .coordinateSpace(name: viewport)
            .padding(.vertical, isShort ? 0 : min(38, size.height * 0.035))
            FeatureActions(feature: features[index], actions: actions, isInline: isShort)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity)
    }

    private func artwork(_ feature: Feature, at position: Int, width: CGFloat, step: CGFloat) -> some View {
        let space = viewport
        let center = size.width / 2
        let flat = reduceMotion
        let shape = RoundedRectangle(cornerRadius: min(24, width / 15), style: .continuous)
        return Button {
            if position == index { actions.showDetail(feature.id) } else { select(position) }
        } label: {
            FeatureArt(game: feature.game)
                .frame(width: width)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.16)) }
                .contentShape(shape)
                .shadow(color: .black.opacity(0.35), radius: 16, y: 10)
        }
        .buttonStyle(ArtworkPressStyle())
        .accessibilityLabel(Text(feature.game.name))
        .accessibilityAddTraits(position == index ? .isSelected : [])
        .accessibilityHint(position == index ? Text("Shows details") : Text(""))
        .contextMenu { GameMenu(game: feature.game, primary: actions) }
        .visualEffect { view, proxy in
            let distance = (proxy.frame(in: .named(space)).midX - center) / step
            let turn = flat ? 0 : min(1, max(-1, distance))
            return view
                .scaleEffect(1 - 0.18 * abs(turn))
                .rotation3DEffect(.degrees(-Double(turn) * 23), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
                .brightness(-Double(abs(turn)) * 0.23)
        }
        .coverTransitionSource(feature.id, shape: shape)
    }

    private func select(_ position: Int) {
        guard features.indices.contains(position) else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.44, bounce: 0.12)) {
            target = features[position].id
        }
    }
}

/// Which of the player's games Home leads with, as "Your Games" and its place among them.
struct FeaturePosition: View {
    let index: Int
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Text("Your Games")
                .textCase(.uppercase)
                .tracking(2)
            if count > 1 {
                Text("\(index + 1) of \(count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy, value: index)
            }
        }
        .font(.subheadline.weight(.medium))
        .accessibilityElement(children: .combine)
    }
}

struct ArtworkPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.966 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .spring(duration: configuration.isPressed ? 0.16 : 0.32), value: configuration.isPressed)
    }
}

/// A game's art blurred across the page behind it and washed with the page's own background,
/// lightly behind the artwork and almost whole further down, so text keeps its usual colours
/// over it in light and dark.
struct GameAtmosphere: View {
    let game: Game

    var body: some View {
        CoverBackdrop(game: game, file: game.banner)
            .overlay {
                Rectangle()
                    .fill(.background)
                    .mask {
                        LinearGradient(colors: [0.6, 0.35, 0.8, 0.94].map { Color.black.opacity($0) }, startPoint: .top, endPoint: .bottom)
                    }
            }
            .allowsHitTesting(false)
    }
}

/// The chosen game's name, what is new with it and its buttons, stacked under the banner or,
/// where the screen is short, side by side on one line.
private struct FeatureActions: View {
    let feature: Feature
    let actions: GameActions
    let isInline: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ink: Color = colorScheme == .dark ? .white : .black
        let paper: Color = colorScheme == .dark ? .black : .white
        let layout = isInline ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 22))
        layout {
            VStack(alignment: isInline ? .leading : .center, spacing: isInline ? 2 : 5) {
                Text(feature.game.name)
                    .font(isInline ? .title3.bold() : .largeTitle.bold())
                    .lineLimit(isInline ? 2 : 3)
                    .minimumScaleFactor(0.8)
                reasonLine
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(isInline ? 1 : nil)
            }
            .frame(maxWidth: isInline ? 320 : 580, alignment: isInline ? .leading : .center)
            .fixedSize(horizontal: isInline, vertical: false)
            .multilineTextAlignment(isInline ? .leading : .center)
            .id(feature.id)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: feature.id)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button(action: perform) {
                        Label(buttonTitle, systemImage: symbol)
                            .labelStyle(.titleAndIcon)
                            .font(.headline)
                            .foregroundStyle(paper)
                            .frame(minWidth: 100)
                            #if os(macOS)
                            .padding(.horizontal, 24)
                            .frame(minHeight: 44)
                            .background(ink, in: .capsule)
                            #endif
                    }
                    #if os(macOS)
                    .buttonStyle(ArtworkPressStyle())
                    #else
                    .buttonStyle(.glassProminent)
                    .tint(ink)
                    #endif
                    Button("Game Settings", systemImage: "slider.horizontal.3") {
                        app.push(.gameSettings(feature.id))
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .buttonStyle(.glass)
                }
                .controlSize(isInline ? .large : .extraLarge)
            }
        }
    }

    private var symbol: String {
        switch feature.action {
        case .join: "person.2.fill"
        case .play: "play.fill"
        case .showDetail: "info.circle.fill"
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
        case .added:
            Text("New on This Device")
        case .preparing:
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

struct FeatureArt: View {
    let game: Game
    @State private var artwork = GameArtwork()

    var body: some View {
        let banner = artwork.image(for: game.banner)
        Group {
            if artwork.isMissing(game.banner) {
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
                        }
                    }
            }
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .clipped()
        .contentShape(.rect)
        .gameArtwork(game.banner, into: $artwork)
    }

    static let aspectRatio: CGFloat = 16 / 9
}
