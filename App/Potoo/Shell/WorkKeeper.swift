import Observation
import PotooAppModel

extension WorkKeeper {
    /// Runs without windows too: the work goes on in a Mac app whose window was closed.
    func follow(_ players: PlayersModel) {
        Task {
            for await tasks in Observations({ players.app?.downloads.tasks ?? [] }) {
                update(tasks)
            }
        }
    }
}
