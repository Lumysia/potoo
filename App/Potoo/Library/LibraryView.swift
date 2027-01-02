import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @State private var getting: GameOffer?
    @State private var gridWidth: CGFloat = 0
    @Environment(\.sheetOrigins) private var origins
    @Environment(\.showChoices) private var showChoices
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scenePhase

    private var isWide: Bool { width == .regular }

    var body: some View {
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if model.isEmpty, let reason = model.unreadable {
                UnreadableLibrary(reason: reason, model: model)
            } else if model.isEmpty {
                NoGamesYet()
            } else {
                library
            }
        }
        .navigationTitle("Library")
        .tabRootTitle()
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            DownloadsToolbarItem(app: app, section: .library)
            if !model.isEmpty {
                ToolbarItem {
                    Button("Build Hosts", systemImage: BarItem.buildHosts.symbol, action: showHosts)
                        .controllerFocus(isInBar: true, shape: .circle, action: showHosts)
                        .neutralTint()
                }
                .sheetOrigin(.buildHosts, in: origins)
            }
        }
        .controllerBar()
        .task(id: scenePhase) { if scenePhase == .active { await model.reload() } }
        .presentsSheet(item: $getting) { offer in
            GetGameSheet(offer: offer) { plan in await model.get(plan) }.sheetSize()
        }
    }

    private var library: some View {
        let games = model.shown
        return ScrollViewReader { scroller in
            gameScroll(games)
                .inputCommands(handle, keys: handleKey)
                .onChange(of: model.selection) { _, selection in
                    if let selection { scroller.scrollTo(selection) }
                }
        }
    }

    private func gameScroll(_ games: [Game]) -> some View {
        ScrollView {
            VStack(spacing: 32) {
                #if os(macOS)
                Text("Library")
                    .font(.largeTitle.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                #endif
                if !model.games.isEmpty {
                    VStack(spacing: 14) {
                        HStack {
                            SectionHeading(title: model.filter == .installed ? Text("Installed") : Text("Your Games"), count: Text("\(games.count) Total"))
                            LibraryViewOptions(model: model)
                                .labelStyle(.iconOnly)
                                .menuIndicator(.hidden)
                                .menuStyle(.button)
                                .buttonStyle(.glass)
                                .buttonBorderShape(.circle)
                                .controlSize(.large)
                        }
                        installed(games)
                    }
                }
                ForEach(model.shelves) { shelf in
                    VStack(spacing: 14) {
                        SectionHeading(title: Text("Available from \(shelf.host.name)"), count: Text("\(shelf.offers.count) Not Installed"))
                        CoverLayout(shelf.offers, isWide: isWide) { offer in
                            OfferTile(offer: offer, platform: model.platformName(of: offer.id), isSelected: model.selection == offer.id) { actions.showDetail(offer.id) } get: { getting = offer }
                        } row: { offer in
                            OfferRow(offer: offer, platform: model.platformName(of: offer.id), isSelected: model.selection == offer.id) { actions.showDetail(offer.id) } get: { getting = offer }
                        }
                    }
                }
                ForEach(model.waiting) { games in
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeading(title: Text("Not Ready on \(games.host.name)"), count: Text("\(games.names.count) Games"))
                        WaitingGamesRows(games: games)
                        if games.isHere, games.needsOwner {
                            Button("Build Hosts", action: showHosts)
                                .controllerFocus(shape: .capsule, action: showHosts)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !app.gameFiles.endings.isEmpty, model.filter == .all, model.searchText.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        AddGameFilesButton()
                        AddGameFilesText()
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: isWide ? 1500 : 800)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { gridWidth = $0 }
            .padding(.horizontal, LibraryGrid.margin)
            .padding(.vertical, 12)
            .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: model.filter)
            .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: model.platform)
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: model.order)
        }
    }

    @ViewBuilder
    private func installed(_ games: [Game]) -> some View {
        if !games.isEmpty {
            CoverLayout(games, isWide: isWide) { game in
                GameTile(game: game, platform: model.platformName(of: game.id), primary: actions, isSelected: model.selection == game.id)
            } row: { game in
                GameRow(game: game, platform: model.platformName(of: game.id), primary: actions, isSelected: model.selection == game.id)
            }
        } else if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView.search(text: model.searchText)
        } else if model.filter == .installed {
            ContentUnavailableView("No Installed Games", systemImage: "arrow.down.circle", description: Text("Games installed on this device appear here."))
        }
    }

    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            let before = model.selection
            model.moveSelection(direction, columns: isWide ? LibraryGrid.columnCount(fitting: gridWidth) : LibraryGrid.rowColumnCount(fitting: gridWidth))
            return model.selection != before
        case .activate:
            if let game = model.selectedGame {
                actions.open(game)
            } else if let offer = model.selectedOffer {
                getting = offer
            } else {
                return false
            }
            return true
        case .menu:
            guard let game = model.selectedGame else { return false }
            showChoices(actions.menuPanel(for: game))
            return true
        default:
            return false
        }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isEmpty else { return .ignored }
        switch press.key {
        case .space:
            guard let selection = model.selectedGame?.id ?? model.selectedOffer?.id else { return .ignored }
            actions.showDetail(selection)
        case .delete, .deleteForward:
            guard let game = model.selectedGame else { return .ignored }
            actions.remove(game.id)
        default:
            return .ignored
        }
        return .handled
    }

    private func showHosts() {
        app.open(.buildHosts)
    }

    private var actions: GameActions {
        GameActions(app: app)
    }
}

private struct SectionHeading: View {
    let title: Text
    let count: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            title
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            count
                .font(.headline.weight(.regular))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CoverLayout<Item: Identifiable, Tile: View, Row: View>: View {
    let items: [Item]
    let isWide: Bool
    @ViewBuilder let tile: (Item) -> Tile
    @ViewBuilder let row: (Item) -> Row
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ items: [Item], isWide: Bool, @ViewBuilder tile: @escaping (Item) -> Tile, @ViewBuilder row: @escaping (Item) -> Row) {
        self.items = items
        self.isWide = isWide
        self.tile = tile
        self.row = row
    }

    private var transition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97))
    }

    var body: some View {
        if isWide {
            LazyVGrid(columns: LibraryGrid.columns, alignment: .leading, spacing: LibraryGrid.rowSpacing) {
                ForEach(items) { item in
                    tile(item).id(item.id).transition(transition)
                }
            }
        } else {
            LazyVGrid(columns: LibraryGrid.rowColumns, alignment: .leading, spacing: LibraryGrid.rowListSpacing) {
                ForEach(items) { item in
                    row(item).id(item.id).transition(transition)
                }
            }
        }
    }
}

private struct UnreadableLibrary: View {
    let reason: Reason
    let model: LibraryModel

    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t Read Your Library", systemImage: "exclamationmark.triangle")
        } description: {
            Text(reason.message)
        } actions: {
            AsyncButton("Try Again") { await model.reload() }
        }
    }
}

struct NoGamesYet: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?

    var body: some View {
        ContentUnavailableView {
            Label("No Games Yet", systemImage: "gamecontroller")
        } description: {
            Text("Games you add from a build host appear here.")
        } actions: {
            if app.library.isEmpty {
                Button("Build Hosts", action: showHosts)
                    .buttonStyle(.borderedProminent)
                    .controllerFocus(isDefault: true, shape: .capsule, action: showHosts)
            } else {
                Button("Library", action: showLibrary)
                    .buttonStyle(.borderedProminent)
                    .controllerFocus(isDefault: true, shape: .capsule, action: showLibrary)
            }
            if !app.gameFiles.endings.isEmpty { AddGameFilesButton() }
            if let players, players.guideWaits {
                AsyncButton("Continue Setup") { await players.showGuide() }
                    .controllerFocus(shape: .capsule)
            }
        }
        .controllerFocusGroup()
    }

    private func showHosts() {
        app.open(.buildHosts)
    }

    private func showLibrary() {
        app.open(.section(.library))
    }
}

private struct LibraryViewOptions: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Menu {
            Picker("Show", selection: $model.filter) { tags(Self.filters) }
            if !model.platforms.isEmpty {
                Picker("Platform", selection: $model.platform) { tags(platforms) }
            }
            Picker("Sort By", selection: $model.order) { tags(Self.orders) }
        } label: {
            Label("View Options", systemImage: "line.3.horizontal.decrease")
        }
        .controllerOpens(options, isInBar: true, shape: .circle)
    }

    private static var filters: [(value: LibraryModel.Filter, name: Text)] {
        [(.all, Text("All Games")), (.installed, Text("Installed"))]
    }

    private var platforms: [(value: GamePlatformID?, name: Text)] {
        [(nil, Text("All Platforms"))] + model.platforms.map { ($0.id, Text(verbatim: $0.name)) }
    }

    private static var orders: [(value: LibraryModel.Order, name: Text)] {
        [(.recent, Text("Recently Played")), (.name, Text("Name"))]
    }

    private func tags<Value: Hashable>(_ options: [(value: Value, name: Text)]) -> some View {
        ForEach(options, id: \.value) { $0.name.tag($0.value) }
    }

    private var options: ChoiceList {
        ChoiceList(id: "view-options", title: Text("View Options"), sections: [
            Self.filters.map { choice($0, \.filter) },
            model.platforms.isEmpty ? [] : platforms.map { choice($0, \.platform) },
            Self.orders.map { choice($0, \.order) },
        ])
    }

    private func choice<Value: Hashable>(_ option: (value: Value, name: Text), _ setting: ReferenceWritableKeyPath<LibraryModel, Value>) -> Choice {
        Choice(id: "\(option.value)", title: option.name, isChecked: model[keyPath: setting] == option.value) { model[keyPath: setting] = option.value }
    }
}
