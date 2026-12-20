import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @State private var getting: LibraryModel.Offer?
    @State private var updateFailure: Reason?
    @State private var gridWidth: CGFloat = 0
    @FocusState private var gridHasFocus: Bool
    @Environment(\.sheetOrigins) private var origins
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var width

    /// Whether there is width for a grid: a Mac window, an iPad that isn't squeezed to a column.
    private var isWide: Bool { width == .regular }

    var body: some View {
        @Bindable var app = app
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if model.games.isEmpty, model.offers.isEmpty {
                NoGamesYet()
            } else {
                library
            }
        }
        .navigationTitle("Library")
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            #if os(macOS)
            if app.downloads.tasks.first != nil {
                ToolbarItem {
                    Button("Downloads", systemImage: "arrow.down.circle") { app.isShowingDownloads = true }
                        .symbolEffect(.pulse, isActive: app.downloads.isActive && !reduceMotion)
                        .popover(isPresented: $app.isShowingDownloads, arrowEdge: .bottom) {
                            DownloadsView(model: app.downloads).popoverSize()
                        }
                }
            }
            #endif
            if app.services.isAvailable(.buildHosts), !model.games.isEmpty {
                ToolbarItem {
                    Button("Add Game", systemImage: "plus") { app.open(.addGame) }
                }
                .sheetOrigin(.addGame, in: origins)
            }
        }
        .sheet(item: $getting) { offer in
            GetGameSheet(offer: offer, model: model).sheetSize()
        }
        .sheet(isPresented: $app.isAddingGame) {
            AddGameView(model: app.addGame())
                .sheetSize()
                .growsFrom(model.games.isEmpty ? nil : .addGame, in: origins)
        }
    }

    private var library: some View {
        let games = model.shown
        return ScrollViewReader { scroller in
            gameScroll(games)
                .focusable()
                .focused($gridHasFocus)
                .focusEffectDisabled()
                .onKeyPress(phases: [.down, .repeat], action: handle)
                .onChange(of: model.selection) { _, selection in
                    if let selection { scroller.scrollTo(selection) }
                }
                #if os(macOS)
                .defaultFocus($gridHasFocus, true)
                .onAppear { gridHasFocus = true }
                #endif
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
                if isWide {
                    if hasBanner {
                        HStack(alignment: .top, spacing: 16) {
                            downloads
                            updates
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    downloads
                    updates
                }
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
                                GameTile(game: game, primary: actions, isSelected: gridHasFocus && model.selection == game.id)
                                    .id(game.id)
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                            }
                        }
                    } else {
                        LazyVStack(spacing: 22) {
                            ForEach(games) { game in
                                GameRow(game: game, primary: actions)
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
                                    OfferTile(offer: offer) { getting = offer }
                                }
                            }
                        } else {
                            LazyVStack(spacing: 22) {
                                ForEach(shelf.offers) { offer in
                                    OfferRow(offer: offer) { getting = offer }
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

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard isWide, press.modifiers.isEmpty else { return .ignored }
        let columns = LibraryGrid.columnCount(fitting: gridWidth)
        switch press.key {
        case .leftArrow: model.moveSelection(.left, columns: columns)
        case .rightArrow: model.moveSelection(.right, columns: columns)
        case .upArrow: model.moveSelection(.up, columns: columns)
        case .downArrow: model.moveSelection(.down, columns: columns)
        case .return:
            guard let game = model.selectedGame else { return .ignored }
            actions.primary(for: game)
        case .space:
            guard let game = model.selectedGame else { return .ignored }
            actions.showDetail(game.id)
        case .delete, .deleteForward:
            guard let game = model.selectedGame else { return .ignored }
            actions.remove(game.id)
        default: return .ignored
        }
        return .handled
    }

    @ViewBuilder
    private var updates: some View {
        let waiting = model.updates
        if !waiting.isEmpty {
            HStack(spacing: 14) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green.gradient)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(waiting.count == 1 ? "Update Available" : "Updates Available").font(.headline)
                    Text(waiting.map(\.name).formatted(.list(type: .and))).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                AsyncButton {
                    updateFailure = await model.updateAll()
                } label: {
                    Text(waiting.count == 1 ? "Update" : "Update All").fontWeight(.semibold).frame(minWidth: 48)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .padding(16)
            .background(.green.opacity(0.1), in: .rect(cornerRadius: 22))
            .frame(maxWidth: isWide ? LibraryGrid.bannerWidth : .infinity)
            .failureAlert($updateFailure)
        }
    }

    @ViewBuilder
    private var downloads: some View {
        #if os(iOS)
        @Bindable var app = app
        if let task = app.downloads.tasks.first {
            Button {
                app.isShowingDownloads = true
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.title)
                        .foregroundStyle(.blue.gradient)
                        .symbolEffect(.pulse, isActive: app.downloads.isActive && !reduceMotion)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Downloads").font(.headline)
                        Text(task.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.forward")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(16)
                .background(.blue.opacity(0.1), in: .rect(cornerRadius: 22))
                .contentShape(.rect(cornerRadius: 22))
            }
            .buttonStyle(ArtworkPressStyle())
            .frame(maxWidth: isWide ? LibraryGrid.bannerWidth : .infinity)
            .popover(isPresented: $app.isShowingDownloads) {
                DownloadsView(model: app.downloads).popoverSize()
            }
        }
        #endif
    }

    /// Whether anything stands above the games: a download under way here, an update waiting.
    private var hasBanner: Bool {
        #if os(iOS)
        app.downloads.tasks.first != nil || !model.updates.isEmpty
        #else
        !model.updates.isEmpty
        #endif
    }

    private var actions: GameActions {
        GameActions(app: app)
    }
}

/// What Home and the Library say before the device has any game.
struct NoGamesYet: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ContentUnavailableView {
            Label("No Games Yet", systemImage: "gamecontroller")
        } description: {
            Text("Games you add from a build host appear here.")
        } actions: {
            if app.services.isAvailable(.buildHosts) {
                Button("Add Game") { app.open(.addGame) }
                    .buttonStyle(.borderedProminent)
            } else {
                Text("Adding games from a build host arrives in a later version of Potoo.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct LibraryViewOptions: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Menu {
            Picker("Show", selection: $model.filter) {
                Text("All Games").tag(LibraryModel.Filter.all)
                Text("Installed").tag(LibraryModel.Filter.installed)
            }
            Picker("Sort By", selection: $model.order) {
                Text("Recently Played").tag(LibraryModel.Order.recent)
                Text("Name").tag(LibraryModel.Order.name)
            }
        } label: {
            Label("View Options", systemImage: "line.3.horizontal.decrease")
        }
    }
}

/// The picture of a game a host offers and this device doesn't have yet.
private struct OfferCover: View {
    let offer: LibraryModel.Offer
    @State private var artwork = GameArtwork()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GameCover.defaultRadius, style: .continuous)
        shape
            .fill(.gray.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = artwork.image(for: offer.cover) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(.white.opacity(0.9))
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
    let get: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OfferCover(offer: offer)
                .overlay(alignment: .bottomTrailing) {
                    TileAction(isShown: showsAction, action: get) { Text("Get") }
                        .accessibilityLabel(Text("Get \(offer.game.name)"))
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.game.name).font(.headline).lineLimit(2)
                if let version = offer.game.versions.last {
                    Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
                }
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
    let get: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            OfferCover(offer: offer)
                .frame(width: 62)
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.game.name).font(.headline).lineLimit(3)
                if let version = offer.game.versions.last {
                    Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: get) {
                Text("Get").fontWeight(.semibold).frame(minWidth: 48)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel(Text("Get \(offer.game.name)"))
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
            InstallPlanView(plan: offer.plan, hostName: offer.host.name) { plan in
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
