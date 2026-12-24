import PotooAppModel
import PotooInterface
import SwiftUI

struct FeatureCarousel: View {
    let features: [Feature]
    let index: Int
    @Binding var selection: TitleID?
    let actions: GameActions
    let size: CGSize
    let height: CGFloat
    var focus: HomeFocus?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var header: CGFloat = 0
    @State private var controls: CGFloat = 0

    static func isShort(_ size: CGSize) -> Bool { size.height < 440 }

    private var isInline: Bool { Self.isShort(size) && !typeSize.isAccessibilitySize }

    var body: some View {
        let gap = FeatureMetrics.gap(isInline: isInline)
        let margin = FeatureMetrics.margin(isInline: isInline)
        let above = header > 0 ? header + gap : 0
        let art = FeatureMetrics.artWidth(pageWidth: size.width, room: height - above - controls - gap - 2 * margin)
        let row = art / FeatureArt.aspectRatio + 2 * margin
        VStack(spacing: 0) {
            #if os(macOS)
            FeaturePosition(index: index, count: features.count)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, HomeMetrics.margin)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { header = $0 }
                .padding(.bottom, gap)
            #endif
            VStack(spacing: gap) {
                FeatureBanners(features: features, index: index, selection: $selection, actions: actions, artWidth: art, margin: margin, isFocused: focus == .lead)
                    .frame(height: row)
                FeatureActions(feature: features[index], actions: actions, isInline: isInline, isSettingsFocused: focus == .settings)
                    .padding(.horizontal, 20)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { controls = $0 }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: max(height, above + row + gap + controls), alignment: .top)
    }
}

private nonisolated enum FeatureMetrics {
    static let minimumArtWidth: CGFloat = 160
    static let maximumArtWidth: CGFloat = 960
    static let gap: CGFloat = 18
    static let inlineGap: CGFloat = 10
    static let spacing: CGFloat = 14

    static func gap(isInline: Bool) -> CGFloat { isInline ? inlineGap : gap }

    static func margin(isInline: Bool) -> CGFloat { isInline ? 0 : 24 }

    static func artWidth(pageWidth: CGFloat, room: CGFloat) -> CGFloat {
        let share = pageWidth < 600 ? 0.78 : 0.62
        return max(minimumArtWidth, min(pageWidth * share, room * FeatureArt.aspectRatio, maximumArtWidth))
    }
}

private struct FeatureBanners: View {
    let features: [Feature]
    let index: Int
    @Binding var selection: TitleID?
    let actions: GameActions
    let artWidth: CGFloat
    let margin: CGFloat
    let isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(idType: TitleID.self)
    @State private var isDragged = false
    @State private var rowWidth: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: FeatureMetrics.spacing) {
                ForEach(Array(features.enumerated()), id: \.element.id) { position, feature in
                    artwork(feature, at: position)
                        .onGeometryChange(for: Bool.self) { proxy in
                            abs(proxy.frame(in: .scrollView(axis: .horizontal)).midX - rowWidth / 2) < (artWidth + FeatureMetrics.spacing) / 2
                        } action: { isCentred in
                            if isCentred, isDragged, feature.id != selection { selection = feature.id }
                        }
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            let turn = reduceMotion ? 0 : min(1, max(-1, phase.value))
                            return content
                                .scaleEffect(1 - 0.14 * abs(turn))
                                .rotation3DEffect(.degrees(-turn * 20), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
                                .brightness(-abs(turn) * 0.2)
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, margin)
        }
        .contentMargins(.horizontal, max(0, (rowWidth - artWidth) / 2), for: .scrollContent)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition($position, anchor: .center)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { rowWidth = $0 }
        .onScrollPhaseChange { _, new in
            if new == .interacting { isDragged = true }
            guard new == .idle, isDragged else { return }
            if let landed = position.viewID(type: TitleID.self), landed != selection { selection = landed }
            isDragged = false
        }
        .onChange(of: features.indices.contains(index) ? features[index].id : nil, initial: true) { _, chosen in
            guard let chosen, position.viewID(type: TitleID.self) != chosen, !isDragged else { return }
            withAnimation(reduceMotion ? nil : .smooth) { position.scrollTo(id: chosen, anchor: .center) }
        }
        .hoverArrows(canGoBack: index > 0, canGoForward: index < features.count - 1, goBack: { select(index - 1) }, goForward: { select(index + 1) })
    }

    private func artwork(_ feature: Feature, at position: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(24, artWidth / 15), style: .continuous)
        return Button {
            if position == index { actions.showDetail(feature.id) } else { select(position) }
        } label: {
            FeatureArt(game: feature.game)
                .frame(width: artWidth)
                .clipShape(shape)
                .contentShape(shape)
                .shadow(color: Theme.shadow.opacity(0.3), radius: 14, y: 8)
                .inputFocus(isFocused && position == index, .lift)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(feature.game.name))
        .accessibilityAddTraits(position == index ? .isSelected : [])
        .accessibilityHint(position == index ? Text("Shows details") : Text(""))
        .gameContextMenu(feature.game, primary: actions)
        .coverTransitionSource(feature.id, shape: shape)
    }

    private func select(_ position: Int) {
        guard features.indices.contains(position) else { return }
        selection = features[position].id
    }
}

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

struct GameAtmosphere: View {
    let game: Game

    var body: some View {
        CoverBackdrop(game: game, file: game.banner)
            .overlay { Rectangle().fill(.ultraThinMaterial) }
            .allowsHitTesting(false)
    }
}

private struct FeatureActions: View {
    let feature: Feature
    let actions: GameActions
    let isInline: Bool
    let isSettingsFocused: Bool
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
                underReason
            }
            .frame(maxWidth: isInline ? 320 : 580, alignment: isInline ? .leading : .center)
            .fixedSize(horizontal: isInline, vertical: false)
            .multilineTextAlignment(isInline ? .leading : .center)
            .id(feature.id)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: feature.id)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button { actions.perform(feature) } label: {
                        Label(buttonTitle, systemImage: symbol)
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(paper)
                            .padding(.horizontal, 12)
                            .frame(minWidth: 100)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(ink)
                    .disabled(!feature.canPerform)
                    Button("Game Settings", systemImage: "slider.horizontal.3") {
                        app.showGameSettings(feature.id)
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.primary)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .inputFocus(isSettingsFocused, .ring(.circle))
                }
                .font(.headline)
                .buttonBorderShape(.capsule)
                .controlSize(isInline ? .large : .extraLarge)
            }
        }
    }

    private var symbol: String {
        switch feature.action {
        case .play, .bringForward: "play.fill"
        case .stop: "stop.fill"
        case .showDetail: "info.circle.fill"
        case .showRoom: "person.2.fill"
        }
    }

    @ViewBuilder
    private var reasonLine: some View {
        switch feature.reason {
        case .lastPlayed(let date):
            Text("Played \(date, format: .relative(presentation: .named))")
        case .updated:
            Text("Starts with its new version next time")
        case .added:
            Text("New on This Device")
        case .preparing:
            LivePreparation(game: feature.game) { preparation in
                PreparationLine(preparation: preparation)
                    .frame(maxWidth: isInline ? 320 : 380, alignment: isInline ? .leading : .center)
            }
        case .now(let now):
            NowLine(now: now)
        }
    }

    private var underReason: some View {
        let isUpdateShown = feature.game.hasUpdate && feature.game.install.preparation == nil
        return Label("Update Available", systemImage: "arrow.down.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .opacity(isUpdateShown ? 1 : 0)
            .accessibilityHidden(!isUpdateShown)
            .overlay(alignment: isInline ? .leading : .center) {
                if feature.reason == .preparing {
                    LivePreparation(game: feature.game) { preparation in
                        if preparation.isUnderWay {
                            PreparationBar(fraction: preparation.fraction)
                                .frame(width: Self.barWidth)
                        }
                    }
                }
            }
    }

    private static let barWidth: CGFloat = 240

    private var buttonTitle: LocalizedStringKey {
        switch feature.action {
        case .play: "Play"
        case .stop: "Stop"
        case .showDetail: "View"
        case .bringForward: "Back to Game"
        case .showRoom: "Show Room"
        }
    }
}

extension Feature {
    var canPerform: Bool {
        if case .stop(let isStoppable) = action { isStoppable } else { true }
    }
}

extension GameActions {
    func perform(_ feature: Feature) {
        guard feature.canPerform else { return }
        switch feature.action {
        case .play: play(feature.game.id)
        case .stop: stop(feature.game.id)
        case .showDetail: showDetail(feature.game.id)
        case .bringForward: bringForward()
        case .showRoom(let room): showRoom(room)
        }
    }
}

private struct NowLine: View {
    let now: NowPlaying
    @Environment(AppModel.self) private var app

    var body: some View {
        if let room = now.room {
            Button {
                Task { await app.play.showRoom(room.id) }
            } label: {
                HStack(spacing: 6) {
                    LiveDot()
                    RoomCount(room: room)
                    faces(room.others)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows the room"))
        } else if let since = now.since {
            HStack(spacing: 6) {
                LiveDot()
                PlayingFor(since: since)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func faces(_ others: [Seat]) -> some View {
        if !others.isEmpty {
            HStack(spacing: -6) {
                ForEach(others.prefix(3), id: \.number) { seat in
                    PersonIconView(person: seat.person, size: 20)
                        .background(.background, in: .circle)
                        .overlay(Circle().stroke(.background, lineWidth: 1.5))
                }
            }
            .accessibilityHidden(true)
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
                            .shadow(color: Theme.shadow.opacity(0.3), radius: 12, y: 6)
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
