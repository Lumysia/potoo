import PotooAppModel
import PotooInterface
import SwiftUI

/// The games a chat can be invited to play, as menu buttons: each opens the Play panel on Play
/// Together, and the room it opens invites the chat, if there is one. A menu's content is only built once it
/// opens, so the games are found beforehand by `findsGamesToPlayTogether`.
struct PlayTogetherGames: View {
    let games: [Game]
    let chat: InviteChat
    @Environment(AppModel.self) private var app

    var body: some View {
        ChoiceMenu(sections: Self.choices(games, inviting: chat, app: app).sections)
    }

    /// The same games as choices, for a controller's menu panel too.
    static func choices(_ games: [Game], inviting chat: InviteChat?, app: AppModel) -> ChoiceList {
        let choices = games.isEmpty
            ? [Choice(id: "none", title: Text("No Games to Play Together"), isEnabled: false) {}]
            : games.map { game in Choice(id: "\(game.id)", title: Text(verbatim: game.name)) { Task { await app.playTogether(game.id, inviting: chat) } } }
        return ChoiceList(id: "play-together", title: Text("Play Together"), choices: choices)
    }
}

extension View {
    /// Keeps `games` to the library's games that can open a room, the last played first.
    func findsGamesToPlayTogether(_ games: Binding<[Game]>) -> some View {
        modifier(FindsGamesToPlayTogether(games: games))
    }
}

private struct FindsGamesToPlayTogether: ViewModifier {
    @Binding var games: [Game]
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.task(id: app.library.games.map(\.id)) {
            let recent = app.library.games.sorted { lhs, rhs in
                if lhs.lastPlayed != rhs.lastPlayed { return (lhs.lastPlayed ?? .distantPast) > (rhs.lastPlayed ?? .distantPast) }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            games = await app.play.playableTogether(recent)
        }
    }
}
