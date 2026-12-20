import PotooAppModel
import PotooInterface
import SwiftUI

struct HomeSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HomeView(model: app.home(on: app.identity.burrow))
            .id(app.identity.burrow.map(ObjectIdentifier.init))
    }
}

private struct HomeView: View {
    @State private var model: HomeModel
    @State private var confirmingInstall: Game?
    @State private var selection: TitleID?
    @ScaledMetric(relativeTo: .title2) private var shelfPeek = HomeMetrics.shelfPeek
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var app

    init(model: HomeModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .navigationTitle(model.features.isEmpty ? Text("Home") : Text(""))
            .toolbarTitleDisplayMode(.inline)
            .meButton()
            .installConfirmation($confirmingInstall)
            .task { await model.follow() }
    }

    @ViewBuilder
    private var content: some View {
        if !model.library.isLoaded {
            ProgressView()
        } else if model.library.games.isEmpty {
            NoGamesYet()
        } else {
            GeometryReader { proxy in
                let features = model.features
                let index = features.firstIndex { $0.id == selection } ?? 0
                ScrollView {
                    VStack(alignment: .leading, spacing: HomeMetrics.sectionSpacing) {
                        if !features.isEmpty {
                            FeatureCarousel(features: features, index: index, selection: $selection,
                                            actions: actions, size: proxy.size, height: heroHeight(in: proxy))
                        } else {
                            Button("Library", systemImage: "square.grid.2x2") { app.open(.section(.library)) }
                                .buttonStyle(.glass)
                                .padding(.horizontal, HomeMetrics.margin)
                        }
                        shelves
                    }
                    .padding(.vertical, HomeMetrics.verticalPadding)
                }
                .scrollBounceBehavior(.basedOnSize)
                .background {
                    if !features.isEmpty {
                        ZStack {
                            GameAtmosphere(game: features[index].game)
                                .id(features[index].id)
                                .transition(.opacity)
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: features[index].id)
                        .ignoresSafeArea()
                    }
                }
                .onChange(of: features.map(\.id)) { _, ids in
                    if let selection, !ids.contains(selection) { self.selection = ids.first }
                }
                #if os(iOS)
                .toolbar {
                    if !features.isEmpty {
                        ToolbarItem(placement: .topBarLeading) {
                            FeaturePosition(index: index, count: features.count)
                                .fixedSize()
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                }
                #endif
            }
        }
    }

    private func heroHeight(in proxy: GeometryProxy) -> CGFloat {
        if FeatureCarousel.isShort(proxy.size) { return proxy.size.height + proxy.safeAreaInsets.bottom }
        let page = proxy.size.height - 2 * HomeMetrics.verticalPadding
        return model.continuePlaying.isEmpty ? page : page - shelfPeek - HomeMetrics.sectionSpacing
    }

    @ViewBuilder
    private var shelves: some View {
        if !model.continuePlaying.isEmpty {
            Shelf("Continue Playing") {
                ForEach(model.continuePlaying) { game in
                    ContinuePlayingCover(game: game, actions: actions)
                }
            }
        }
    }

    private var actions: GameActions {
        GameActions(app: app, confirmingInstall: $confirmingInstall)
    }
}

/// A row that scrolls sideways, under its title when it has one, as each of Home's sections is.
/// Whatever lies past the edge shows there, which is how the row says there is more.
private struct Shelf<Content: View>: View {
    let title: LocalizedStringKey?
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, HomeMetrics.margin)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: HomeMetrics.shelfSpacing) {
                    content
                }
                .scrollTargetLayout()
            }
            .safeAreaPadding(.horizontal, HomeMetrics.margin)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

enum HomeMetrics {
    static let margin: CGFloat = 24
    static let shelfSpacing: CGFloat = 12
    static let sectionSpacing: CGFloat = 32
    static let verticalPadding: CGFloat = 12
    static let shelfPeek: CGFloat = 96
}

/// A recently played game, its cover alone as in Apple's Games: the player knows the game.
private struct ContinuePlayingCover: View {
    let game: Game
    let actions: GameActions
    @ScaledMetric(relativeTo: .largeTitle) private var side = Self.baseSide

    var body: some View {
        CoverButton(game: game, primary: actions)
            .frame(width: side)
            .coverTransitionSource(game.id)
            .gameContextMenu(game, primary: actions)
    }

    private static var baseSide: CGFloat {
        #if os(macOS)
        120
        #else
        100
        #endif
    }
}
