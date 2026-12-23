import PotooAppModel
import SwiftUI

extension View {
    /// A window's views see only what its own root puts in the environment.
    func appModels(_ app: AppModel, players: PlayersModel) -> some View {
        environment(app).environment(players).environment(players.pictures).chosenAccent(app.appearance)
    }
}
