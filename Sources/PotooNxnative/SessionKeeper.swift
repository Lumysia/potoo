#if os(macOS) || os(Linux)
import Foundation
import PotooInterface

/// Starts a session's game and looks after its saves until the last one is kept and sent, whether the app is still open or not.
package protocol SessionKeeper: Sendable {
    /// Returns once the game runs. `held` is the folder's keeper lock, which the keeper lets go when it is done.
    func start(_ folder: SessionFolder, of engine: EngineID, held: FileHandle) async throws(Reason)
}

extension SessionKeeper {
    /// Returns the game's process.
    package func start(_ job: SessionJob, in folder: SessionFolder, of engine: EngineID) async throws(Reason) -> Int32 {
        try folder.write(job)
        let held = try AliveLock(file: folder.keeper).hold()
        defer { try? held.close() }
        try await start(folder, of: engine, held: held)
        guard let pid = folder.readProcessID() else { throw Reason.launchFailed.with(["phase": "keeper"]) }
        return pid
    }
}

/// What an engine's games need besides being started and having their saves sent.
package protocol GameFollower: Sendable {
    func play(_ game: PlayedGame) async
    /// Leaves in the session's folder what the game's end has to tell.
    func finish(_ exit: ExitRecord?, seen: Date?) async
}

package protocol FollowedGames: Sendable {
    func follower(of folder: SessionFolder, _ job: SessionJob) -> (any GameFollower)?
}

/// The keeping itself, in whichever process it is done.
package struct SessionKeeping: Sendable {
    private let games: any FollowedGames
    private let saves: any SharedSaves
    private let history: any SaveHistoryWriter

    package init(_ games: any FollowedGames, saves: any SharedSaves, history: any SaveHistoryWriter) {
        self.games = games
        self.saves = saves
        self.history = history
    }

    /// Returns once the game runs; the task ends when its last save is kept and sent.
    package func start(_ folder: SessionFolder) async throws(Reason) -> Task<Void, Never> {
        let job = try folder.takeJob()
        guard let follower = games.follower(of: folder, job), let facts = folder.readFacts() else { throw Reason.damagedFile.with(["file": folder.url.lastPathComponent]) }
        let (exits, exited) = AsyncStream<ExitRecord>.makeStream()
        let game = try PlayedGame.start(job.launch, alive: AliveLock(file: folder.alive)) { exit in
            exited.yield(exit)
            exited.finish()
        }
        folder.write(processID: game.pid)
        let beating = folder.beating(every: job.pace.beat)
        let sender = job.sends.map { SessionSender($0, in: folder, facts, saves: saves, history: history, pace: job.pace) }
        await sender?.start()
        await follower.play(game)
        return Task {
            for await exit in exits { await follower.finish(exit, seen: nil) }
            await sender?.finish()
            beating.cancel()
        }
    }
}
#endif
