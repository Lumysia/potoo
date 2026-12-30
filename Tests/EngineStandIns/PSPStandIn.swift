import Foundation
import PotooBuildHost
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooParts
import PotooPSP
@testable import PotooPPSSPP

/// The engine's Mac app, which reads one file and plays from the memory stick it names.
package struct PSPStandIn: StandIn {
    static let script = """
    #!/bin/sh
    here="$(dirname "$0")"; cp "$1" "$here/config"; env | sort > "$here/env"
    save="$(sed 's/.*"memory":"\\([^"]*\\)".*/\\1/; s/\\\\\\//\\//g' "$1")/PSP/SAVEDATA"
    mkdir -p "$save"; cat "$save/progress.sav" > "$here/loaded" 2>/dev/null
    trap 'echo ended; exit 0' TERM
    for step in $(cat "$here/steps"); do
      case $step in
        frame) echo "first frame" ;;
        save:*) printf '%s' "${step#save:}" > "$save/progress.sav" ;;
        go:*) while [ ! -f "$here/${step#go:}" ]; do \(testIsThere) || exit 0; sleep 0.02; done ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        crash) exit 134 ;;
        unfit) echo "failed: The patch is for another disc."; echo ended; exit 1 ;;
        fail) echo "failed: unreadable"; echo ended; exit 1 ;;
        exit:*) echo ended; exit "${step#exit:}" ;;
      esac
    done
    """

    package let root: URL
    package let saves = ShelfOfSaves()
    package let build: InstalledBuild
    package var program: URL { build.folder.appendingPathComponent(PSPGame.app).appendingPathComponent("Contents/MacOS/PPSSPP") }
    var places: URL { root.appendingPathComponent("engine/ppsspp", isDirectory: true) }
    var home: PSPHome { PSPHome(title: places.appendingPathComponent("titles/\(Self.title.rawValue)", isDirectory: true)) }

    package init(root: URL, kinds: Set<SaveKind>) throws {
        self.root = root
        let made = root.appendingPathComponent("made/ppsspp", isDirectory: true), app = made.appendingPathComponent("app", isDirectory: true), assets = made.appendingPathComponent("assets", isDirectory: true)
        try Self.install(Data(Self.script.utf8), at: app.appendingPathComponent("Contents/MacOS/PPSSPP"), runs: true)
        try Self.install(Data("shader".utf8), at: assets.appendingPathComponent("shaders/a.fsh"))
        let game = made.appendingPathComponent("game")
        try Self.install(Data("disc".utf8), at: game)
        let files: [Digest: URL] = ["engine": made.appendingPathComponent("engine.tar"), "assets": made.appendingPathComponent("assets.tar"), "game": game]
        try FolderArchive.write(app, to: files["engine"]!)
        try FolderArchive.write(assets, to: files["assets"]!)
        let entries = [
            PartList.Entry(path: PSPGame.app, chunk: "engine", form: .archive),
            PartList.Entry(path: PSPGame.assets, chunk: "assets", form: .archive),
            PartList.Entry(path: PSPGame.file(ending: "iso"), chunk: "game", form: .file),
        ]
        let manifest = ArtifactManifest(engine: .ppsspp, engineCommit: "2a0dc186", title: Self.title, gameBuild: "ULUS10041-1.00", buildKey: "key", chunks: [], engineData: try PartList(entries: entries).engineData())
        build = InstalledBuild(request: "request-1", artifact: manifest, files: files, folder: root.appendingPathComponent("installs/ppsspp", isDirectory: true))
        try PartList(entries: entries).lay(build, in: build.folder)
    }

    package func runtime(beside nxnative: NxnativeRuntime, pace: SessionPace) -> any EngineRuntime { runtime(saves: nxnative.saves, keeper: KeeperProgram.standIn(in: root), pace: pace) }

    package func runtime() -> GameAppRuntime {
        runtime(saves: saves, keeper: KeptHere(GameKeeper(PSPEngine(), root: places, saves: saves), saves: saves), pace: Self.pace)
    }

    /// Runs the stand-in where a device without child apps runs the engine's framework.
    package func runtimeInApp(_ launcher: any GameLauncher) throws -> GameAppRuntime {
        try Self.install(Data(), at: build.folder.appendingPathComponent(PSPGame.framework).appendingPathComponent("PPSSPP"))
        let engine = PSPEngine(.framework), keeper = KeptHere(GameKeeper(engine, root: places, saves: saves), saves: saves, launcher: launcher)
        return GameAppRuntime(engine, root: places, saves: saves, keeper: keeper, launcher: launcher, pace: Self.pace)
    }

    private func runtime(saves: any SharedSaves, keeper: any SessionKeeper, pace: SessionPace) -> GameAppRuntime {
        GameAppRuntime(PSPEngine(), root: places, saves: saves, keeper: keeper, launcher: ChildGames(), pace: pace)
    }
}
