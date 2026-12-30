import PotooAppModel
import PotooInterface
import SwiftUI

struct GameOption: Identifiable {
    let id: TitleID
    let name: String
    var detail: String?
}

struct GameShelf {
    var title: LocalizedStringKey?
    let games: [GameOption]
}

struct GameList: View {
    let title: LocalizedStringKey
    let shelves: [GameShelf]
    let picked: TitleID?
    var takesAll = false
    let pick: (TitleID?) -> Void
    @State private var searchText = ""

    var body: some View {
        let query = SearchQuery(searchText)
        let found = shelves.map { shelf in GameShelf(title: shelf.title, games: shelf.games.filter { query.matches($0.name) }) }.filter { !$0.games.isEmpty }
        SettingsForm(isSearching: !query.isEmpty) {
            if takesAll, query.isEmpty {
                Section {
                    PickedRow(isPicked: picked == nil) { pick(nil) } label: { Text("All Games") }
                }
            }
            ForEach(found.indices, id: \.self) { index in
                Section {
                    ForEach(found[index].games) { row($0) }
                } header: {
                    if let title = found[index].title { Text(title) }
                }
            }
        }
        .sidebarSearch(text: $searchText)
        .overlay {
            if found.isEmpty, !query.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inline)
    }

    private func row(_ game: GameOption) -> some View {
        PickedRow(isPicked: picked == game.id) { pick(game.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: game.name)
                if let detail = game.detail {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
