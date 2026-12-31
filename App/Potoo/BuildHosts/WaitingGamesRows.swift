import PotooAppModel
import SwiftUI

/// Why a build host can't build these games yet, and their names.
struct WaitingGamesRows: View {
    let games: WaitingGames

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(games.reason.message)
                if games.needsOwner, !games.isHere {
                    Text("Open Potoo on that Mac to fix it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: games.needsOwner ? "exclamationmark.triangle" : "clock")
        }
        ForEach(games.names, id: \.self) { name in
            Text(verbatim: name)
                .foregroundStyle(.secondary)
        }
    }
}
