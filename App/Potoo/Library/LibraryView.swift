import PotooAppModel
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @Namespace private var covers

    var body: some View {
        @Bindable var app = app
        content
            .navigationTitle("Library")
            .searchable(text: $model.searchText)
            .toolbar {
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
                                .frame(minWidth: 320, minHeight: 360)
                                .presentationCompactAdaptation(.sheet)
                        }
                    }
                }
                ToolbarItem {
                    Button {
                        app.isAddingGame = true
                    } label: {
                        Label("Add Game", systemImage: "plus")
                    }
                    .keyboardShortcut("n")
                }
                ToolbarItem {
                    LibraryViewOptions(model: model)
                }
            }
            .sheet(isPresented: $app.isAddingGame) {
                AddGameView(model: app.addGame())
            }
            .navigationDestination(for: LibraryDestination.self) { destination in
                switch destination {
                case .game(let title):
                    GameDetailView(model: app.detail(of: title))
                        #if os(iOS)
                        .navigationTransition(.zoom(sourceID: title, in: covers))
                        #endif
                case .installOptions(let title):
                    InstallOptionsView(model: app.installOptions(of: title))
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.isLoaded {
            ProgressView()
        } else if model.games.isEmpty {
            ContentUnavailableView {
                Label("No Games Yet", systemImage: "gamecontroller")
            } description: {
                Text("Games you add from a build host appear here, ready to install on this device.")
            } actions: {
                Button("Add Game") { app.isAddingGame = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if model.shown.isEmpty {
            if model.searchText.isEmpty {
                ContentUnavailableView("No Installed Games", systemImage: "arrow.down.circle", description: Text("Games installed on this device appear here."))
            } else {
                ContentUnavailableView.search(text: model.searchText)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let featured = model.featured {
                        link(to: featured) { FeaturedGame(game: featured) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 16, alignment: .top)], alignment: .leading, spacing: 24) {
                        ForEach(model.grid) { game in
                            link(to: game) { GameCard(game: game) }
                        }
                    }
                }
                .padding()
            }
        }
    }

    private func link(to game: Game, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: LibraryDestination.game(game.id)) {
            label()
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .matchedTransitionSource(id: game.id, in: covers)
        #endif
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
