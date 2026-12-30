import Foundation
import PotooInProcess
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
    func play(_ game: any RunningGame) async
    /// Returns once what the game has saved so far is kept, or after a while.
    func settle() async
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
    private let launcher: any GameLauncher

    package init(_ games: any FollowedGames, saves: any SharedSaves, history: any SaveHistoryWriter, launcher: any GameLauncher) {
        self.games = games
        self.saves = saves
        self.history = history
        self.launcher = launcher
    }

    /// Returns once the game runs; the task ends when its last save is kept and sent.
    package func start(_ folder: SessionFolder) async throws(Reason) -> Task<Void, Never> {
        let job = try folder.takeJob()
        guard let follower = games.follower(of: folder, job), let facts = folder.readFacts() else { throw Reason.damagedFile.with(["file": folder.url.lastPathComponent]) }
        let sender = job.sends.map { SessionSender($0, in: folder, facts, saves: saves, history: history, pace: job.pace) }
        let (exits, exited) = AsyncStream<ExitRecord>.makeStream()
        let game = try await launcher.start(job.launch, alive: AliveLock(file: folder.alive), leaving: {
            await follower.settle()
            await sender?.hurry()
        }, exited: { exit in
            exited.yield(exit)
            exited.finish()
        })
        folder.write(processID: game.pid)
        let beating = folder.beating(every: job.pace.beat)
        await sender?.start()
        await follower.play(game)
        return Task {
            for await exit in exits {
                #if os(iOS)
                let time = await BackgroundTime("cloud save")
                #endif
                await follower.finish(exit, seen: nil)
                await sender?.finish()
                #if os(iOS)
                await time.end()
                #endif
            }
            beating.cancel()
        }
    }
}

/// Keeps the games of the app's own process.
package struct KeptHere: SessionKeeper {
    private let keeping: SessionKeeping

    package init(_ keeping: SessionKeeping) {
        self.keeping = keeping
    }

    package func start(_ folder: SessionFolder, of engine: EngineID, held: FileHandle) async throws(Reason) {
        let mine = FileHandle(fileDescriptor: dup(held.fileDescriptor), closeOnDealloc: true)
        let last = try await keeping.start(folder)
        Task {
            await last.value
            AliveLock.letGo(mine)
        }
    }
}
