import Observation
import PotooAppModel

extension WorkKeeper {
    func follow(_ players: PlayersModel) {
        Task {
            for await tasks in Observations({ players.app?.downloads.tasks ?? [] }) {
                update(tasks)
            }
        }
        #if os(iOS)
        Task {
            for await isInRoom in Observations({ players.app?.play.now?.room != nil || players.app?.calls?.watching != nil }) {
                self.isInRoom = isInRoom
            }
        }
        Task {
            for await isTesting in Observations({ players.app?.callTests.isRunning == true }) {
                self.isTesting = isTesting
            }
        }
        #endif
    }
}
