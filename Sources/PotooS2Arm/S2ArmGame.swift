import Foundation
import PotooGameApps
import PotooInterface

extension Identifier where Tag == EngineTag {
    public static let s2arm: EngineID = "s2arm"
}

/// A game as the build host makes it: the engine's Mac app, and the folder of the game it plays.
public struct S2ArmGame {
    public static let game = "game"
    public static let app = "engine/S2ArmGame.app"
    public static let control = "ctl/control.nacp"

    private static let program = "Contents/MacOS/s2arm-host"
    private static let main = "exefs/main"

    let folder: URL
    let launcher: URL
    let ownHome: S2ArmHome

    init(in install: URL, title: URL) throws(Reason) {
        folder = install.appendingPathComponent(Self.game, isDirectory: true)
        launcher = install.appendingPathComponent(Self.app, isDirectory: true).appendingPathComponent(Self.program)
        ownHome = S2ArmHome(title: title)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.main).path) else { throw Reason.notInstalled.with(["missing": "code"]) }
        guard FileManager.default.isExecutableFile(atPath: launcher.path) else { throw Reason.damagedFile.with(["missing": "launcher"]) }
    }
}

extension S2ArmGame: GameApp {
    package var home: any GameAppHome { ownHome }

    package func canKeep(_ kinds: Set<SaveKind>) -> Bool { true }

    package func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String {
        "\(S2ArmHome.folder(of: user))/\(part == .device && kinds.contains(.player) ? "save_device" : "save")"
    }

    package func launch(_ players: [GamePlayer], inheriting environment: [String: String]) throws(Reason) -> GameLaunch {
        guard let playing = players.first(where: \.isPlaying) else { throw Reason.unexpected.with(["missing": "user"]) }
        let control = (try? Data(contentsOf: folder.appendingPathComponent(Self.control))) ?? Data()
        let environment = try S2ArmEnvironment(home: ownHome, game: folder, control: control, players: players, playing: playing).values(inheriting: environment)
        return GameLaunch(program: launcher, arguments: [folder.path], environment: environment, output: ownHome.log)
    }
}
