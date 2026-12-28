#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative

/// Starts a session's game and looks after its saves until the last one is kept and sent, whether the app is still open or not.
package protocol SessionKeeper: Sendable {
    /// Returns once the game runs. `held` is the folder's keeper lock, which the keeper lets go when it is done.
    func start(_ folder: SessionFolder, of engine: EngineID, held: FileHandle) async throws(Reason)
}

/// What a keeper needs besides the session's folder. It holds the game's whole environment, so the keeper deletes it as soon as it has read it.
struct SessionJob: Codable, Sendable {
    var launch: GameLaunch
    var cloud: SaveCloudPlace?
    var pace: SessionPace
}

package struct GameKeeper: Sendable {
    private let games: any GameAppEngine
    private let root: URL
    private let saves: any SharedSaves

    package init(_ games: any GameAppEngine, places: NxnativePlaces, saves: any SharedSaves) {
        self.init(games, root: places.folder(of: games.id), saves: saves)
    }

    package init(_ games: any GameAppEngine, root: URL, saves: any SharedSaves) {
        self.games = games
        self.root = root
        self.saves = saves
    }

    /// Returns once the game runs; the task ends when its last save is kept.
    package func start(_ folder: SessionFolder) async throws(Reason) -> Task<Void, Never> {
        let job = try folder.takeJob()
        guard let watch = watch(folder, cloud: job.cloud, pace: job.pace) else { throw Reason.damagedFile.with(["file": folder.played.lastPathComponent]) }
        let (exits, exited) = AsyncStream<ExitRecord>.makeStream()
        let game = try PlayedGame.start(job.launch, alive: AliveLock(file: folder.alive)) { exit in
            exited.yield(exit)
            exited.finish()
        }
        folder.write(processID: game.pid)
        await watch.play(game)
        return Task {
            for await exit in exits { await watch.finish(exit) }
        }
    }

    func watch(_ folder: SessionFolder, cloud: SaveCloudPlace?, pace: SessionPace) -> GameWatch? {
        guard let facts = folder.readFacts(), let record = folder.readPlayed() else { return nil }
        return GameWatch(facts, engine: games.id, folder: folder, home: home(record, of: facts.title), record: record, saves: saves, cloud: cloud, pace: pace)
    }

    func home(_ record: PlayRecord, of title: TitleID) -> any GameAppHome {
        games.home(record.home, title: self.title(title))
    }

    func title(_ title: TitleID) -> URL {
        root.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }
}

extension NxnativePlaces {
    func folder(of engine: EngineID) -> URL {
        root.appendingPathComponent(engine.rawValue, isDirectory: true)
    }
}

extension SessionFolder {
    private var job: URL { url.appendingPathComponent("job.json") }

    func write(_ job: SessionJob) throws(Reason) {
        do {
            let data = try JSONEncoder().encode(job)
            guard FileManager.default.createFile(atPath: self.job.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            throw Reason(error)
        }
    }

    func takeJob() throws(Reason) -> SessionJob {
        do {
            let data = try Data(contentsOf: job)
            try FileManager.default.removeItem(at: job)
            return try JSONDecoder().decode(SessionJob.self, from: data)
        } catch {
            throw Reason(error)
        }
    }
}
#endif
