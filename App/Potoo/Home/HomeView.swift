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
                let isShort = FeatureCarousel.isShort(proxy.size)
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        if !features.isEmpty {
                            VStack(spacing: 18) {
                                #if os(macOS)
                                FeaturePosition(index: index, count: features.count)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, ShelfMetrics.margin)
                                #endif
                                FeatureCarousel(features: features, index: index, selection: $selection,
                                                actions: actions, size: proxy.size)
                            }
                            .frame(minHeight: isShort ? proxy.size.height + proxy.safeAreaInsets.bottom : proxy.size.height * 0.7,
                                   alignment: isShort ? .top : .center)
                        } else {
                            Button("Library", systemImage: "square.grid.2x2") { app.open(.section(.library)) }
                                .buttonStyle(.glass)
                                .padding(.horizontal, ShelfMetrics.margin)
                        }
                        shelves
                    }
                    .padding(.vertical, 12)
                }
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
                    .padding(.horizontal, ShelfMetrics.margin)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: ShelfMetrics.spacing) {
                    content
                }
                .scrollTargetLayout()
            }
            .safeAreaPadding(.horizontal, ShelfMetrics.margin)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

private enum ShelfMetrics {
    static let margin: CGFloat = 24
    static let spacing: CGFloat = 12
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
            .contextMenu { GameMenu(game: game, primary: actions) }
    }

    private static var baseSide: CGFloat {
        #if os(macOS)
        120
        #else
        100
        #endif
    }
}
