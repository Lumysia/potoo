import Observation
import PotooAppModel

extension WorkKeeper {
    /// Keeps up with the games being prepared for as long as the app runs, windows or none, since
    /// the work goes on in a Mac app whose window was closed.
    func follow(_ players: PlayersModel) {
        Task {
            for await tasks in Observations({ players.app?.downloads.tasks ?? [] }) {
                update(tasks)
            }
        }
    }
}
