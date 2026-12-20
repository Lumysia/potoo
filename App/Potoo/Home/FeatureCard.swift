import PotooAppModel
import PotooInterface
import SwiftUI

/// Home's lead: the player's games as a row of banners, the chosen one in the middle with its
/// neighbours turned away at either side, and under it the game's name, what is new with it and
/// what to do next. The page's height is the hero's: the name and the buttons take what they
/// need and the banner the rest, as wide as the page lets it, so the lead fills the page
/// whatever its size, with a peek of the shelves below when there are any. On a short screen (a
/// phone on its side) the name and the buttons share one line to leave the banner the height.
struct FeatureCarousel: View {
    let features: [Feature]
    let index: Int
    @Binding var selection: TitleID?
    let actions: GameActions
    let size: CGSize
    let height: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    static func isShort(_ size: CGSize) -> Bool { size.height < 440 }

    private var isInline: Bool { Self.isShort(size) && !typeSize.isAccessibilitySize }

    var body: some View {
        FeatureLayout(height: height, isInline: isInline) {
            #if os(macOS)
            FeaturePosition(index: index, count: features.count)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HomeMetrics.margin)
            #endif
            FeatureBanners(features: features, index: index, selection: $selection, actions: actions, isInline: isInline)
            FeatureActions(feature: features[index], actions: actions, isInline: isInline)
                .padding(.horizontal, 20)
        }
    }
}

private nonisolated enum FeatureMetrics {
    static let minimumArtWidth: CGFloat = 160
    static let maximumArtWidth: CGFloat = 960
    static let gap: CGFloat = 18
    static let inlineGap: CGFloat = 10

    static func gap(isInline: Bool) -> CGFloat { isInline ? inlineGap : gap }

    static func margin(isInline: Bool) -> CGFloat { isInline ? 0 : 24 }

    static func artWidth(pageWidth: CGFloat, room: CGFloat) -> CGFloat {
        let share = pageWidth < 600 ? 0.78 : 0.62
        return max(minimumArtWidth, min(pageWidth * share, room * FeatureArt.aspectRatio, maximumArtWidth))
    }
}

/// Lays out Home's lead in a height it is given: on a Mac the position line at the top, then the
/// banners and the name and buttons as one group in the middle of what is left. A page too short for
/// the group makes the lead taller than it was given, and the page scrolls.
private struct FeatureLayout: Layout {
    let height: CGFloat
    let isInline: Bool

    private struct Plan {
        var header: CGFloat
        var row: CGFloat
        var actions: CGFloat
        var gap: CGFloat

        var group: CGFloat { row + gap + actions }
        var needed: CGFloat { (header > 0 ? header + gap : 0) + group }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 600
        return CGSize(width: width, height: max(height, layoutPlan(width: width, subviews).needed))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let plan = layoutPlan(width: bounds.width, subviews)
        var top = bounds.minY
        if plan.header > 0 {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: plan.header))
            top += plan.header + plan.gap
        }
        top += max(0, (bounds.maxY - top - plan.group) / 2)
        subviews[subviews.count - 2].place(at: CGPoint(x: bounds.minX, y: top), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: plan.row))
        subviews[subviews.count - 1].place(at: CGPoint(x: bounds.midX, y: top + plan.row + plan.gap), anchor: .top, proposal: ProposedViewSize(width: bounds.width, height: plan.actions))
    }

    private func layoutPlan(width: CGFloat, _ subviews: Subviews) -> Plan {
        let measure = ProposedViewSize(width: width, height: nil)
        let gap = FeatureMetrics.gap(isInline: isInline)
        let header = subviews.count > 2 ? subviews[0].sizeThatFits(measure).height : 0
        let actions = subviews[subviews.count - 1].sizeThatFits(measure).height
        let margin = FeatureMetrics.margin(isInline: isInline)
        let room = height - (header > 0 ? header + gap : 0) - actions - gap - 2 * margin
        let art = FeatureMetrics.artWidth(pageWidth: width, room: room)
        return Plan(header: header, row: art / FeatureArt.aspectRatio + 2 * margin, actions: actions, gap: gap)
    }
}

/// The row of banners, each as wide as the room it was given allows and the chosen one centred.
private struct FeatureBanners: View {
    let features: [Feature]
    let index: Int
    @Binding var selection: TitleID?
    let actions: GameActions
    let isInline: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var target: TitleID?
    @Namespace private var viewport

    var body: some View {
        GeometryReader { row in
            let margin = FeatureMetrics.margin(isInline: isInline)
            let width = FeatureMetrics.artWidth(pageWidth: row.size.width, room: row.size.height - 2 * margin)
            let step = width * (reduceMotion ? 1.04 : 0.74)
            ScrollView(.horizontal) {
                HStack(spacing: step - width) {
                    ForEach(Array(features.enumerated()), id: \.element.id) { position, feature in
                        artwork(feature, at: position, width: width, step: step, center: row.size.width / 2)
                            .zIndex(-Double(abs(position - index)))
                    }
                }
                .scrollTargetLayout()
            }
            .safeAreaPadding(.horizontal, max(0, (row.size.width - width) / 2))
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
            .hoverArrows(canGoBack: index > 0, canGoForward: index < features.count - 1, goBack: { select(index - 1) }, goForward: { select(index + 1) })
            .frame(height: width / FeatureArt.aspectRatio)
            .padding(.vertical, margin)
        }
    }

    private func artwork(_ feature: Feature, at position: Int, width: CGFloat, step: CGFloat, center: CGFloat) -> some View {
        let space = viewport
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
        .gameContextMenu(feature.game, primary: actions)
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
                if feature.game.hasUpdate, feature.game.install.preparation == nil {
                    Label("Update Available", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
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
                    .disabled(!isEnabled)
                    Button("Game Settings", systemImage: "slider.horizontal.3") {
                        app.showGameSettings(feature.id)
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
        case .stop: "stop.fill"
        case .showDetail: "info.circle.fill"
        }
    }

    private var isEnabled: Bool {
        if case .stop(let isStoppable) = feature.action { isStoppable } else { true }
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
        case .stop: "Stop"
        case .showDetail: "View"
        }
    }

    private func perform() {
        switch feature.action {
        case .join(let pass): app.open(.join(pass))
        case .play: actions.play(feature.game.id)
        case .stop: actions.stop(feature.game.id)
        case .showDetail: actions.showDetail(feature.game.id)
        }
    }
}

/// A game's wide art, always 16:9, or its cover over a blurred fill of itself while it has none.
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
