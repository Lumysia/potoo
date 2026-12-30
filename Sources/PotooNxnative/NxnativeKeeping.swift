#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooKeeping

/// nxnative's games tell their own story and clone each save as they make it.
package struct NxnativeGames: FollowedGames {
    package init() {}

    package func follower(of folder: SessionFolder, _ job: SessionJob) -> (any GameFollower)? {
        Follower(folder: folder, control: job.launch.environment[LaunchEnvironment.Switch.control.rawValue].map(ControlSocket.init(path:)))
    }

    private struct Follower: GameFollower {
        let folder: SessionFolder
        let control: ControlSocket?

        func play(_ game: any RunningGame) {}

        func settle() {}

        func finish(_ exit: ExitRecord?, seen: Date?) {
            control?.remove()
            if let exit { folder.write(exit) }
        }
    }
}

struct KeptStarter: GameStarter {
    let runsInThisProcess = false
    let keeper: (any SessionKeeper)?

    func start(_ start: GameStart, overlayRequested: @escaping @Sendable () -> Void, ended: @escaping @Sendable () -> Void) async throws(Reason) -> any GameControl {
        guard let keeper else { throw Reason.unsupported.with(["missing": "keeper"]) }
        let launch = GameLaunch(program: start.layout.launcher, environment: LaunchEnvironment.childEnvironment(start.environment, inheriting: ProcessInfo.processInfo.environment))
        let pid = try await keeper.start(SessionJob(launch: launch, sends: start.sends, pace: start.pace), in: start.folder, of: .nxnative)
        start.folder.ended { _ in ended() }
        return AdoptedGame(pid: pid, control: start.environment[LaunchEnvironment.Switch.control.rawValue].map(ControlSocket.init(path:)))
    }
}
#endif
