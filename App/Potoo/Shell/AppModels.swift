import PotooAppModel
import SwiftUI

extension View {
    func appModels(_ app: AppModel, players: PlayersModel) -> some View {
        environment(app).environment(players).environment(players.pictures).chosenAccent(app.appearance)
    }
}
