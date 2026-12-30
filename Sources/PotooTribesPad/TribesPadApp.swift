import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping

struct TribesPadApp: GameApp {
    private static let owned = "TRIBESPAD_"

    private let place: TribesPadHome
    private let app: URL

    init(in install: URL, title: URL) throws(Reason) {
        place = TribesPadHome(title: title)
        app = install.appendingPathComponent(TribesPadGame.app, isDirectory: true)
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw Reason.damagedFile.with(["missing": "launcher"]) }
    }

    var home: any GameAppHome { place }

    private var program: URL { app.appendingPathComponent("Contents/MacOS/TribesPad") }

    func canKeep(_ kinds: Set<SaveKind>) -> Bool { kinds == [.player] }

    func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String { user }

    func launch(_ players: [GamePlayer], in room: GameRoom?, inheriting environment: [String: String]) throws(Reason) -> GameLaunch {
        guard let player = players.first(where: \.isPlaying) else { throw Reason.unexpected.with(["missing": "user"]) }
        try place.layPrefs(of: player.id, orNew: app.appendingPathComponent(TribesPadGame.prefs, isDirectory: true))
        return GameLaunch(program: program, environment: environment.filter { !$0.key.hasPrefix(Self.owned) }.merging([
            "TRIBESPAD_STORAGE": place.storage.path,
            "TRIBESPAD_LAN_ONLY": "1",
            "TRIBESPAD_PICK": "tribes2",
            "TRIBESPAD_KEEP_STDIO": "1",
        ]) { $1 }, output: place.log)
    }
}
