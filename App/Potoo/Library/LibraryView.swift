import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @State private var confirmingInstall: Game?
    @Environment(\.sheetOrigins) private var origins

    var body: some View {
        @Bindable var app = app
        content
            .navigationTitle("Library")
            .toolbarWithMeButton {
                if !app.downloads.tasks.isEmpty {
                    ToolbarItem {
                        Button {
                            app.isShowingDownloads = true
                        } label: {
                            Label("Downloads", systemImage: "arrow.down.circle")
                        }
                        .symbolEffect(.pulse, isActive: app.downloads.isActive)
                        .popover(isPresented: $app.isShowingDownloads) {
                            DownloadsView(model: app.downloads)
                                .popoverSize()
                        }
                    }
                }
                if app.services.isAvailable(.buildHosts) {
                    ToolbarItem {
                        Button {
                            app.open(.addGame)
                        } label: {
                            Label("Add Game", systemImage: "plus")
                        }
                        .keyboardShortcut("n")
                    }
                    .sheetOrigin(.addGame, in: origins)
                }
                ToolbarItem {
                    LibraryViewOptions(model: model)
                }
            }
            .installConfirmation($confirmingInstall)
            .sheet(isPresented: $app.isAddingGame) {
                AddGameView(model: app.addGame())
                    .sheetSize()
                    .growsFrom(.addGame, in: origins)
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.isLoaded {
            ProgressView()
        } else if model.games.isEmpty {
            NoGamesYet()
        } else if model.shown.isEmpty {
            ContentUnavailableView("No Installed Games", systemImage: "arrow.down.circle", description: Text("Games installed on this device appear here."))
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 16, alignment: .top)], alignment: .leading, spacing: 24) {
                    ForEach(model.shown) { game in
                        GameCard(game: game, primary: actions)
                            .coverTransitionSource(game.id)
                    }
                }
                .padding()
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
