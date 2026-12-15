import PotooAppModel
import PotooInterface
import SwiftUI

/// The Search tab's results: the player's games and friends whose names match.
struct SearchView: View {
    @Bindable var model: SearchModel
    @State private var confirmingInstall: Game?
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            if !model.games.isEmpty {
                Section("Games") {
                    ForEach(model.games) { game in
                        NavigationLink(value: LibraryDestination.game(game.id)) {
                            HStack(spacing: 12) {
                                GameCover(game: game)
                                    .frame(width: 48)
                                    .coverTransitionSource(game.id)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(game.name)
                                    GameStatus(game: game)
                                }
                            }
                        }
                        .contextMenu { GameMenu(game: game, primary: GameActions(app: app, confirmingInstall: $confirmingInstall)) }
                    }
                }
            }
            if !model.people.isEmpty {
                Section("Friends") {
                    ForEach(model.people) { person in
                        Button {
                            app.open(.friend(PersonID(person.id.description)))
                        } label: {
                            Label {
                                Text(verbatim: person.displayName)
                                    .foregroundStyle(.primary)
                            } icon: {
                                PersonAvatarView(person: person, size: 36, showsPresence: true)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if model.isEmpty {
                ContentUnavailableView("Search Potoo", systemImage: "magnifyingglass", description: Text("Find your games and friends by name."))
            } else if model.games.isEmpty, model.people.isEmpty {
                ContentUnavailableView.search(text: model.text)
            }
        }
        .navigationTitle("Search")
        .meButton()
        .searchable(text: $model.text, prompt: Text("Games and Friends"))
        .installConfirmation($confirmingInstall)
    }
}
