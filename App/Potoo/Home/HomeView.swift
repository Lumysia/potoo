import PotooAppModel
import PotooInterface
import SwiftUI

struct HomeSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HomeView(model: app.home())
    }
}

private struct HomeView: View {
    @State private var model: HomeModel
    @ScaledMetric(relativeTo: .title2) private var shelfPeek = HomeMetrics.shelfPeek
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var app
    @State private var updateFailure: Reason?
    @State private var focus = HomeFocus.lead
    @Environment(\.showChoices) private var showChoices

    init(model: HomeModel) {
        _model = State(initialValue: model)
    }

    private func choose(_ title: TitleID?) {
        if app.featured != title { app.featured = title }
    }

    private var selection: Binding<TitleID?> {
        Binding(get: { app.featured }, set: { app.featured = $0 })
    }

    var body: some View {
        content
            .navigationTitle(model.features.isEmpty ? Text("Home") : Text(""))
            .toolbarTitleDisplayMode(.inline)
            .toolbarWithMeButton {
                DownloadsToolbarItem(app: app, section: .home)
                UpdatesToolbarItem(library: model.library, failure: $updateFailure)
            }
            .controllerBar()
            .failureAlert($updateFailure)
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
                let index = Feature.position(of: app.featured, in: features)
                let focused = placedFocus
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: HomeMetrics.sectionSpacing) {
                            if !features.isEmpty {
                                FeatureCarousel(features: features, index: index, selection: selection,
                                                actions: actions, size: proxy.size, height: heroHeight(in: proxy), focus: focused)
                                    .id(HomeRow.lead)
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
                    .inputCommands(handle)
                    .onChange(of: focused) { _, focused in
                        withAnimation(reduceMotion ? nil : .smooth) {
                            if case .shelf = focused {
                                reader.scrollTo(HomeRow.shelf, anchor: .bottom)
                            } else {
                                reader.scrollTo(HomeRow.lead, anchor: .top)
                            }
                        }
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
                    .onChange(of: features.map(\.id), initial: true) {
                        choose(Feature.chosen(app.featured, in: features))
                    }
                    .onChange(of: app.play.now?.title) { _, title in
                        choose(Feature.chosen(app.featured, in: features, started: title))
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
    }

    private var leadTitles: [TitleID] { model.features.map(\.id) }

    private var shelfTitles: [TitleID] { model.continuePlaying.map(\.id) }

    private var placedFocus: HomeFocus {
        focus.placed(lead: leadTitles, shelf: shelfTitles)
    }

    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            let moved = focus.moved(direction, chosen: app.featured, lead: leadTitles, shelf: shelfTitles)
            guard moved.focus != placedFocus || moved.chosen != app.featured else { return false }
            focus = moved.focus
            choose(moved.chosen)
            return true
        case .activate:
            switch placedFocus {
            case .lead:
                if let feature = model.features.first(where: { $0.id == app.featured }) ?? model.features.first {
                    actions.perform(feature)
                } else {
                    app.open(.section(.library))
                }
            case .settings:
                guard let title = app.featured ?? leadTitles.first else { return false }
                app.showGameSettings(title)
            case .shelf(let title):
                guard let game = model.continuePlaying.first(where: { $0.id == title }) else { return false }
                actions.open(game)
            }
            return true
        case .menu:
            guard let game = focusedGame else { return false }
            showChoices(actions.menuPanel(for: game))
            return true
        default:
            return false
        }
    }

    /// The game focus is on, for its menu.
    private var focusedGame: Game? {
        switch placedFocus {
        case .lead: (model.features.first { $0.id == app.featured } ?? model.features.first)?.game
        case .settings: nil
        case .shelf(let title): model.continuePlaying.first { $0.id == title }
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
            Shelf("Continue Playing", focused: placedFocus.shelfTitle) {
                ForEach(model.continuePlaying) { game in
                    ContinuePlayingCover(game: game, actions: actions, isFocused: placedFocus == .shelf(game.id))
                }
            }
            .id(HomeRow.shelf)
        }
    }

    private var actions: GameActions {
        GameActions(app: app)
    }
}

/// A row that scrolls sideways, under its title when it has one, as each of Home's sections is.
/// Whatever lies past the edge shows there, which is how the row says there is more.
private struct Shelf<Content: View>: View {
    let title: LocalizedStringKey?
    let focused: TitleID?
    @ViewBuilder let content: Content
    @State private var position = ScrollPosition()
    @State private var extent = ShelfExtent()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: LocalizedStringKey? = nil, focused: TitleID? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.focused = focused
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
            .scrollPosition($position)
            .onScrollGeometryChange(for: ShelfExtent.self, of: ShelfExtent.init) { extent = $1 }
            .hoverArrows(canGoBack: extent.offset > 1, canGoForward: extent.offset < extent.furthest - 1, goBack: { scroll(by: -1) }, goForward: { scroll(by: 1) })
            .onChange(of: focused) { _, focused in
                guard let focused else { return }
                withAnimation(reduceMotion ? nil : .smooth) { position.scrollTo(id: focused, anchor: .center) }
            }
        }
    }

    private func scroll(by pages: CGFloat) {
        let target = min(max(0, extent.offset + pages * extent.viewport * 0.8), extent.furthest)
        withAnimation { position.scrollTo(x: target - extent.inset) }
    }
}

/// The rows of Home a keyboard's or a controller's focus scrolls the page to.
private enum HomeRow: Hashable {
    case lead
    case shelf
}

private extension HomeFocus {
    var shelfTitle: TitleID? {
        if case .shelf(let title) = self { title } else { nil }
    }
}

private struct ShelfExtent: Equatable {
    var offset: CGFloat = 0
    var viewport: CGFloat = 0
    var content: CGFloat = 0
    var inset: CGFloat = 0

    var furthest: CGFloat { max(0, content - viewport) }

    init() {}

    init(_ geometry: ScrollGeometry) {
        inset = geometry.contentInsets.leading
        offset = geometry.contentOffset.x + inset
        viewport = geometry.containerSize.width - inset - geometry.contentInsets.trailing
        content = geometry.contentSize.width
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
    let isFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var side = Self.baseSide

    var body: some View {
        CoverButton(game: game, primary: actions)
            .inputFocus(isFocused, .lift)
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
