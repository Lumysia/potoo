import PotooAppModel
import PotooInterface
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @Environment(AppModel.self) private var app
    @Namespace private var covers
    @State private var confirmingInstall: Game?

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
                if app.services.isAvailable(.buildHosts) {
                    ToolbarItem {
                        Button {
                            app.open(.addGame)
                        } label: {
                            Label("Add Game", systemImage: "plus")
                        }
                        .keyboardShortcut("n")
                    }
                }
                ToolbarItem {
                    LibraryViewOptions(model: model)
                }
            }
            .failureAlert($model.failure)
            .confirmationDialog(
                confirmingInstall.map { Text("Install \($0.name) on This Device?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { confirmingInstall != nil }, set: { if !$0 { confirmingInstall = nil } }),
                titleVisibility: .visible,
                presenting: confirmingInstall
            ) { game in
                AsyncButton("Install") { await model.install(game.id) }
            } message: { _ in
                Text("The build host prepares it, then this device downloads it.")
            }
            .sheet(isPresented: $app.isAddingGame) {
                AddGameView(model: app.addGame())
                    .sheetSize()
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
                case .gameSettings(let title):
                    SettingsView(model: app.settings(for: title))
                case .workshop(let title):
                    WorkshopView(model: app.workshop(for: title))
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
                if app.services.isAvailable(.buildHosts) {
                    Button("Add Game") { app.open(.addGame) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Text("Adding games from a build host arrives in a later version of Potoo.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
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
                        FeaturedGame(game: featured, primary: actions)
                            .transitionSource(featured.id, in: covers)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 16, alignment: .top)], alignment: .leading, spacing: 24) {
                        ForEach(model.grid) { game in
                            GameCard(game: game, primary: actions)
                                .transitionSource(game.id, in: covers)
                        }
                    }
                }
                .padding()
            }
        }
    }

    private var actions: GameActions {
        GameActions(
            play: { title in Task { await app.play.play(title) } },
            install: { title in confirmingInstall = model.games.first { $0.id == title } },
            showDetail: { title in app.libraryPath.append(.game(title)) }
        )
    }
}

private extension View {
    @ViewBuilder
    func transitionSource(_ id: TitleID, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
        matchedTransitionSource(id: id, in: namespace)
        #else
        self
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
