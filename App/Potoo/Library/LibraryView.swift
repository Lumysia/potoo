import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @State private var getting: LibraryModel.Offer?
    @State private var updateFailure: Reason?
    @State private var gridWidth: CGFloat = 0
    @Environment(\.sheetOrigins) private var origins
    @Environment(\.showChoices) private var showChoices
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var width

    /// Whether there is width for a grid: a Mac window, an iPad that isn't squeezed to a column.
    private var isWide: Bool { width == .regular }

    private var isEmpty: Bool { model.games.isEmpty && model.offers.isEmpty }

    var body: some View {
        @Bindable var app = app
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if isEmpty, let reason = model.unreadable {
                UnreadableLibrary(reason: reason, model: model)
            } else if isEmpty {
                NoGamesYet()
            } else {
                library
            }
        }
        .navigationTitle("Library")
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            DownloadsToolbarItem(app: app, section: .library)
            UpdatesToolbarItem(library: model, failure: $updateFailure)
            if !isEmpty {
                ToolbarItem {
                    Button("Add Game", systemImage: "plus", action: addGame)
                        .controllerFocus(isInBar: true, shape: .circle, action: addGame)
                }
                .sheetOrigin(.addGame, in: origins)
            }
        }
        .controllerBar()
        .failureAlert($updateFailure)
        .sheet(item: $getting) { offer in
            GetGameSheet(offer: offer, model: model).sheetSize()
        }
        .sheet(isPresented: $app.isAddingGame) {
            AddGameView(model: app.addGame(), hosts: app.identity.burrow.map { app.buildHosts(on: $0) })
                .sheetSize()
                .growsFrom(isEmpty ? nil : .addGame, in: origins)
        }
    }

    private func addGame() {
        app.open(.addGame)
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
                        VStack(alignment: .leading, spacing: 3) {
                            (model.filter == .installed ? Text("Installed") : Text("Your Games"))
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("\(games.count) Total")
                                .font(.headline.weight(.regular))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                        Spacer()
                        LibraryViewOptions(model: model)
                            .labelStyle(.iconOnly)
                            .menuIndicator(.hidden)
                            .menuStyle(.button)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .controlSize(.large)
                    }
                    if games.isEmpty, !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView.search(text: model.searchText)
                    } else if games.isEmpty {
                        ContentUnavailableView("No Installed Games", systemImage: "arrow.down.circle", description: Text("Games installed on this device appear here."))
                    } else if isWide {
                        LazyVGrid(columns: LibraryGrid.columns, alignment: .leading, spacing: LibraryGrid.rowSpacing) {
                            ForEach(games) { game in
                                GameTile(game: game, primary: actions, isSelected: model.selection == game.id)
                                    .id(game.id)
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                            }
                        }
                    } else {
                        LazyVStack(spacing: 22) {
                            ForEach(games) { game in
                                GameRow(game: game, primary: actions, isSelected: model.selection == game.id)
                                    .id(game.id)
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                            }
                        }
                    }
                }
                }
                ForEach(model.shelves) { shelf in
                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Available from \(shelf.host.name)")
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text("\(shelf.offers.count) Not Installed")
                                .font(.headline.weight(.regular))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if isWide {
                            LazyVGrid(columns: LibraryGrid.columns, alignment: .leading, spacing: LibraryGrid.rowSpacing) {
                                ForEach(shelf.offers) { offer in
                                    OfferTile(offer: offer, isSelected: model.selection == offer.id) { getting = offer }
                                        .id(offer.id)
                                }
                            }
                        } else {
                            LazyVStack(spacing: 22) {
                                ForEach(shelf.offers) { offer in
                                    OfferRow(offer: offer, isSelected: model.selection == offer.id) { getting = offer }
                                        .id(offer.id)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: isWide ? 1500 : 800)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { gridWidth = $0 }
            .padding(.horizontal, LibraryGrid.margin)
            .padding(.vertical, 12)
            .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: model.filter)
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: model.order)
        }
    }

    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            let before = model.selection
            model.moveSelection(direction, columns: isWide ? LibraryGrid.columnCount(fitting: gridWidth) : 1)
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

    /// Space opens the selected game's page and Delete asks to remove it, as in the Finder.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isEmpty else { return .ignored }
        switch press.key {
        case .space:
            if let game = model.selectedGame {
                actions.showDetail(game.id)
            } else if let offer = model.selectedOffer {
                getting = offer
            } else {
                return .ignored
            }
        case .delete, .deleteForward:
            guard let game = model.selectedGame else { return .ignored }
            actions.remove(game.id)
        default:
            return .ignored
        }
        return .handled
    }

    private var actions: GameActions {
        GameActions(app: app)
    }
}

/// What Home and the Library say before the device has any game.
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

    var body: some View {
        ContentUnavailableView {
            Label("No Games Yet", systemImage: "gamecontroller")
        } description: {
            Text("Games you add from a build host appear here.")
        } actions: {
            Button("Add Game", action: add)
                .buttonStyle(.borderedProminent)
                .controllerFocus(isDefault: true, shape: .capsule, action: add)
        }
        .controllerFocusGroup()
    }

    private func add() {
        app.open(.addGame)
    }
}

/// Which games the grid shows and in what order: the system's menu, and the same options as a
/// controller's menu panel, reached from the toolbar above the grid.
private struct LibraryViewOptions: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Menu {
            Picker("Show", selection: $model.filter) { tags(Self.filters) }
            Picker("Sort By", selection: $model.order) { tags(Self.orders) }
        } label: {
            Label("View Options", systemImage: "line.3.horizontal.decrease")
        }
        .controllerOpens(options, isInBar: true, shape: .circle)
    }

    private static var filters: [(value: LibraryModel.Filter, name: Text)] {
        [(.all, Text("All Games")), (.installed, Text("Installed"))]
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
            Self.orders.map { choice($0, \.order) },
        ])
    }

    private func choice<Value: Hashable>(_ option: (value: Value, name: Text), _ setting: ReferenceWritableKeyPath<LibraryModel, Value>) -> Choice {
        Choice(id: "\(option.value)", title: option.name, isChecked: model[keyPath: setting] == option.value) { model[keyPath: setting] = option.value }
    }
}

/// The picture of a game a host offers and this device doesn't have yet.
private struct OfferCover: View {
    let offer: LibraryModel.Offer
    @State private var artwork = GameArtwork()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GameCover.defaultRadius, style: .continuous)
        shape
            .fill(Theme.placeholder.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = artwork.image(for: offer.cover) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(Theme.onFill.opacity(0.9))
                }
            }
            .clipShape(shape)
            .gameArtwork(offer.cover, into: $artwork)
            .accessibilityHidden(true)
    }
}

/// A host's offer in the grid, with Get where a game's tile has Play.
private struct OfferTile: View {
    let offer: LibraryModel.Offer
    let isSelected: Bool
    let get: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OfferCover(offer: offer)
                .inputFocus(isSelected, .lift)
                .overlay(alignment: .bottomTrailing) {
                    TileAction(isShown: showsAction, action: get) { Text("Get") }
                        .accessibilityLabel(Text("Get \(offer.game.name.resolved())"))
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.game.name.resolved()).font(.headline).lineLimit(2)
                if let version = offer.game.versions.last {
                    Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
                }
                OfferHosts(offer: offer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onHover { isHovered = $0 }
    }

    private var showsAction: Bool {
        #if os(macOS)
        isHovered
        #else
        true
        #endif
    }
}

private struct OfferRow: View {
    let offer: LibraryModel.Offer
    let isSelected: Bool
    let get: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            OfferCover(offer: offer)
                .frame(width: 62)
                .inputFocus(isSelected, .lift)
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.game.name.resolved()).font(.headline).lineLimit(3)
                if let version = offer.game.versions.last {
                    Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
                }
                OfferHosts(offer: offer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: get) {
                Text("Get").fontWeight(.semibold).frame(minWidth: 48)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel(Text("Get \(offer.game.name.resolved())"))
        }
    }
}

private struct GetGameSheet: View {
    let offer: LibraryModel.Offer
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var failure: Reason?

    var body: some View {
        NavigationStack {
            InstallPlanView(sources: offer.sources) { plan in
                failure = await model.get(plan)
                if failure == nil { dismiss() }
            }
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .failureAlert($failure)
        }
    }
}

private struct OfferHosts: View {
    let offer: LibraryModel.Offer

    var body: some View {
        if !offer.otherHosts.isEmpty {
            Text("Also on \(offer.otherHosts.map(\.name).formatted(.list(type: .and)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
