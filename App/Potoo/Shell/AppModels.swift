import PotooAppModel
import SwiftUI

extension View {
    /// The models Potoo's views read from the environment. Every window's root applies it,
    /// since a window's views see only what its own root puts there.
    func appModels(_ app: AppModel, players: PlayersModel) -> some View {
        environment(app).environment(players).environment(players.pictures).chosenAccent(app.appearance)
    }
}
