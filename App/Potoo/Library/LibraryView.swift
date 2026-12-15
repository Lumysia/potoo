import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @State private var confirmingInstall: Game?
    @Environment(\.sheetOrigins) private var origins
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var app = app
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if model.games.isEmpty {
                NoGamesYet()
            } else {
                library
            }
        }
        .navigationTitle("Library")
        #if os(iOS)
        .toolbarTitleDisplayMode(.inlineLarge)
        #endif
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            if app.services.isAvailable(.buildHosts), !model.games.isEmpty {
                ToolbarItem {
                    Button("Add Game", systemImage: "plus") { app.open(.addGame) }
                        .keyboardShortcut("n")
                }
                .sheetOrigin(.addGame, in: origins)
            }
        }
        .installConfirmation($confirmingInstall)
        .sheet(isPresented: $app.isAddingGame) {
            AddGameView(model: app.addGame())
                .sheetSize()
                .growsFrom(model.games.isEmpty ? nil : .addGame, in: origins)
        }
    }

    private var library: some View {
        let games = model.shown
        return ScrollView {
            VStack(spacing: 32) {
                #if os(macOS)
                Text("Library")
                    .font(.largeTitle.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                #endif
                downloads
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
            .frame(maxWidth: 800)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: model.filter)
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: model.order)
        }
    }

    @ViewBuilder
    private var downloads: some View {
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
            .popover(isPresented: $app.isShowingDownloads) {
                DownloadsView(model: app.downloads).popoverSize()
            }
        }
    }

    private var actions: GameActions {
        GameActions(app: app, confirmingInstall: $confirmingInstall)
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
                    .keyboardShortcut("n")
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
