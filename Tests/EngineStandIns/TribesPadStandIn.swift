import Foundation
import PotooBuildHost
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooParts
@testable import PotooTribesPad

/// The port, which plays from the storage folder it is given and follows no links in it.
package struct TribesPadStandIn: StandIn {
    static let script = """
    #!/bin/sh
    here="$(dirname "$0")"; env | sort > "$here/env"
    save="$TRIBESPAD_STORAGE/Game/base/prefs"
    [ -L "$save" ] && exit 1
    mkdir -p "$save"; cat "$save/progress.sav" > "$here/loaded" 2>/dev/null
    end() { echo "TribesPad: original process shutdown completed, code=$1"; exit "$1"; }
    trap 'end 0' TERM
    for step in $(cat "$here/steps"); do
      case $step in
        frame) echo "TribesPad: first frame" ;;
        save:*) printf '%s' "${step#save:}" > "$save/progress.sav" ;;
        go:*) while [ ! -f "$here/${step#go:}" ]; do \(testIsThere) || exit 0; sleep 0.02; done ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        crash) exit 134 ;;
        exit:*) end "${step#exit:}" ;;
      esac
    done
    """

    package let root: URL
    package let saves = ShelfOfSaves()
    package let build: InstalledBuild
    package var program: URL { build.folder.appendingPathComponent(TribesPadGame.app).appendingPathComponent("Contents/MacOS/TribesPad") }
    private var places: URL { root.appendingPathComponent("engine/tribespad", isDirectory: true) }
    var home: TribesPadHome { TribesPadHome(title: places.appendingPathComponent("titles/\(Self.title.rawValue)", isDirectory: true)) }

    package init(root: URL, kinds: Set<SaveKind>) throws {
        self.root = root
        let made = root.appendingPathComponent("made/tribespad", isDirectory: true), app = made.appendingPathComponent("app", isDirectory: true)
        try Self.install(Data(Self.script.utf8), at: app.appendingPathComponent("Contents/MacOS/TribesPad"), runs: true)
        try Self.install(Data("defaults".utf8), at: app.appendingPathComponent("\(TribesPadGame.prefs)/controls.cs"))
        let files: [Digest: URL] = ["app": made.appendingPathComponent("app.tar")]
        try FolderArchive.write(app, to: files["app"]!)
        let list = try PartList(entries: [PartList.Entry(path: TribesPadGame.app, chunk: "app", form: .archive)])
        let manifest = ArtifactManifest(engine: .tribesPad, engineCommit: "98ea20d3", title: Self.title, gameBuild: "tribes2-fe054cc0263a", buildKey: "key", chunks: [], engineData: try list.engineData())
        build = InstalledBuild(request: "request-1", artifact: manifest, files: files, folder: root.appendingPathComponent("installs/tribespad", isDirectory: true))
        try list.lay(build, in: build.folder)
    }

    package func runtime(beside nxnative: NxnativeRuntime, pace: SessionPace) -> any EngineRuntime { runtime(saves: nxnative.saves, keeper: KeeperProgram.standIn(in: root), pace: pace) }

    package func runtime() -> GameAppRuntime {
        runtime(saves: saves, keeper: KeptHere(GameKeeper(TribesPadEngine(), root: places, saves: saves), saves: saves), pace: Self.pace)
    }

    private func runtime(saves: any SharedSaves, keeper: any SessionKeeper, pace: SessionPace) -> GameAppRuntime {
        GameAppRuntime(TribesPadEngine(), root: places, saves: saves, keeper: keeper, launcher: ChildGames(), pace: pace)
    }
}
