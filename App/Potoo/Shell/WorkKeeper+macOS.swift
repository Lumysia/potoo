#if os(macOS)
import PotooAppModel
import PotooSystem

/// Keeps this Mac from sleeping for being idle while a game is being prepared on it.
@MainActor
final class WorkKeeper {
    static let shared = WorkKeeper()

    private let awake = SleepHold(reason: "Preparing a game")

    func update(_ tasks: [DownloadsModel.Task]) {
        awake.set(tasks.contains(where: \.isWorking))
    }
}
#endif
