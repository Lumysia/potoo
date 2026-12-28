#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative

package struct GameKeeper: FollowedGames {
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

    package func follower(of folder: SessionFolder, _ job: SessionJob) -> (any GameFollower)? {
        watch(folder, pace: job.pace)
    }

    func watch(_ folder: SessionFolder, pace: SessionPace) -> GameWatch? {
        guard let facts = folder.readFacts(), let record = folder.readPlayed() else { return nil }
        return GameWatch(facts, engine: games.id, folder: folder, home: home(record, of: facts.title), record: record, saves: saves, pace: pace)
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
#endif
