import PotooAppModel
import SwiftUI

struct LibraryView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        content
            .navigationTitle("Library")
            .searchable(text: $model.searchText)
            .toolbar {
                ToolbarItem {
                    LibraryViewOptions(model: model)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if !model.isLoaded {
            ProgressView()
        } else if model.games.isEmpty {
            ContentUnavailableView("No Games Yet", systemImage: "gamecontroller", description: Text("Games you add from a build host appear here, ready to install on this device."))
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
                        FeaturedGame(game: featured)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 16, alignment: .top)], alignment: .leading, spacing: 24) {
                        ForEach(model.grid) { game in
                            GameCard(game: game)
                        }
                    }
                }
                .padding()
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
