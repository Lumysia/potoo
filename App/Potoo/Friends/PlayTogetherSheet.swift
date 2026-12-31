import PotooAppModel
import PotooInterface
import SwiftUI

struct PlayTogetherSheet: View {
    let chat: InviteChat?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var games: (recent: [Game], others: [Game])?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Play Together")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
                .controllerBack()
        }
        .task(id: app.library.games.map(\.id)) { games = await app.gamesToPlayTogether() }
    }

    @ViewBuilder
    private var content: some View {
        if let games, !games.recent.isEmpty || !games.others.isEmpty {
            GameList(title: "Play Together", shelves: [
                GameShelf(title: "Recently Played", games: options(games.recent)),
                GameShelf(title: games.recent.isEmpty ? "Games" : "Other Games", games: options(games.others)),
            ], picked: nil) { game in
                guard let game else { return }
                Task { await app.playTogether(game, inviting: chat) }
            }
        } else if games != nil {
            ContentUnavailableView("No Games to Play Together", systemImage: "gamecontroller", description: Text("Games you can play with friends appear here."))
        } else {
            ProgressView()
        }
    }

    private func options(_ games: [Game]) -> [GameOption] {
        games.map { GameOption(id: $0.id, name: $0.name) }
    }
}
