import PotooAppModel
import PotooInterface
import SwiftUI

/// Home's pages of the player's own games, edge to edge, one at a time: the game's art, why it
/// is here now and one button.
struct HeroCarousel: View {
    static let heightFraction: CGFloat = 0.62

    let features: [Feature]
    let actions: GameActions
    @State private var current: TitleID?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(features) { feature in
                    HeroPage(feature: feature, actions: actions)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $current)
        .containerRelativeFrame(.vertical) { height, _ in max(height * Self.heightFraction, 380) }
        .overlay(alignment: .bottom) {
            if features.count > 1 {
                PageDots(pages: features.map(\.id), current: $current)
                    .padding(.bottom, 16)
            }
        }
        #if os(macOS)
        .overlay {
            if features.count > 1 {
                PageArrows(pages: features.map(\.id), current: $current)
            }
        }
        #endif
        .onAppear { current = current ?? features.first?.id }
    }
}

private struct HeroPage: View {
    let feature: Feature
    let actions: GameActions
    @State private var isWide = false
    @Environment(AppModel.self) private var app

    var body: some View {
        HeroBackdrop(game: feature.game)
            .backgroundExtensionEffect()
            .overlay {
                if isWide {
                    HStack(alignment: .center, spacing: 32) {
                        caption
                            .frame(maxHeight: .infinity, alignment: .bottom)
                        Spacer(minLength: 0)
                        if !hasArt { cover(fraction: 0.5) }
                    }
                    .padding(.horizontal, 48)
                    .padding(.bottom, 48)
                } else {
                    VStack(spacing: 24) {
                        Spacer(minLength: 0)
                        if !hasArt {
                            cover(fraction: 0.34)
                            Spacer(minLength: 0)
                        }
                        caption
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 48)
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height * 1.2 } action: { isWide = $0 }
            .contextMenu { GameMenu(game: feature.game, primary: actions) }
    }

    private var hasArt: Bool { feature.game.banner != nil }

    private func cover(fraction: CGFloat) -> some View {
        GameCover(game: feature.game)
            .containerRelativeFrame(.vertical) { height, _ in height * fraction }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
    }

    private var caption: some View {
        VStack(alignment: isWide ? .leading : .center, spacing: 6) {
            Text(eyebrow)
                .font(.subheadline.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            Text(feature.game.name)
                .font(.largeTitle.bold())
                .lineLimit(2)
            reasonLine
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(action: perform) {
                Text(buttonTitle)
                    .frame(maxWidth: 240)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(.top, 10)
        }
        .multilineTextAlignment(isWide ? .leading : .center)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: isWide ? 520 : .infinity, alignment: isWide ? .leading : .center)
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

/// The page's backdrop: the game's wide art filling it, or its cover blurred to fill it while
/// it has none, darkened where text sits.
private struct HeroBackdrop: View {
    let game: Game
    @State private var art: CGImage?

    var body: some View {
        CoverBackdrop(game: game)
            .overlay {
                if let art {
                    Image(decorative: art, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .overlay {
                LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            }
            .animation(.default, value: art == nil)
            .task(id: game.banner) { art = await GameCover.load(game.banner) }
    }
}

private struct PageDots: View {
    let pages: [TitleID]
    @Binding var current: TitleID?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(pages, id: \.self) { page in
                Capsule()
                    .fill(.white.opacity(page == current ? 1 : 0.45))
                    .frame(width: page == current ? 18 : 7, height: 7)
            }
        }
        .animation(.snappy, value: current)
        .accessibilityElement()
        .accessibilityLabel(Text("Page \((pages.firstIndex { $0 == current } ?? 0) + 1) of \(pages.count)"))
        .accessibilityAdjustableAction { direction in
            current = pages.page(from: current, by: direction == .increment ? 1 : -1)
        }
    }
}

#if os(macOS)
private struct PageArrows: View {
    let pages: [TitleID]
    @Binding var current: TitleID?

    var body: some View {
        HStack {
            arrow("chevron.backward", label: "Previous", offset: -1)
            Spacer()
            arrow("chevron.forward", label: "Next", offset: 1)
        }
        .padding(.horizontal, 12)
    }

    private func arrow(_ symbol: String, label: LocalizedStringKey, offset: Int) -> some View {
        Button {
            withAnimation { current = pages.page(from: current, by: offset) }
        } label: {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.title.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 88)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
#endif

private extension [TitleID] {
    func page(from current: TitleID?, by offset: Int) -> TitleID? {
        guard let index = firstIndex(where: { $0 == current }) else { return first }
        return self[(index + offset + count) % count]
    }
}
