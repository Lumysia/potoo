import Foundation
import PotooBuildHost
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooNxnative
@testable import PotooMacNative
import PotooParts

package struct MacNativeStandIn: StandIn {
    static let script = """
    #!/bin/sh
    data="$HOME/Library/Application Support/MacNativeGames/Lantern"; logs="$HOME/Library/Logs/MacNativeGames"
    here="$(dirname "$0")"; env | sort > "$here/env"
    user=$(grep '^\\*' "$data/profile/users.txt" | cut -c2-33); save="$data/profile/save/$user"
    device="$data/profile/save/device"
    mkdir -p "$save"; for from in "$save" "$device"; do cat "$from/progress.sav" >> "$here/loaded" 2>/dev/null; done
    for step in $(cat "$here/steps"); do
      case $step in
        frame) echo "[boot] 0.2 first presented frame" >> "$logs/lantern.log" ;;
        save:*) printf '%s' "${step#save:}" > "$save/progress.sav" ;;
        device:*) mkdir -p "$device"; printf '%s' "${step#device:}" > "$device/progress.sav" ;;
        go:*) while [ ! -f "$here/${step#go:}" ]; do \(testIsThere) || exit 0; sleep 0.02; done ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        crash) exit 134 ;;
        exit:*) echo "2026 lantern[$$] [exit] exit-test (code ${step#exit:}): asked" >> "$logs/exits.log"; exit "${step#exit:}" ;;
      esac
    done
    """

    package let root: URL
    package let saves = ShelfOfSaves()
    package let build: InstalledBuild
    package var program: URL { build.folder.appendingPathComponent("game/Game.app/Contents/MacOS/lantern") }
    var places: URL { root.appendingPathComponent("engine/macnative", isDirectory: true) }
    var home: MacNativeHome { MacNativeHome(title: places.appendingPathComponent("titles/\(Self.title.rawValue)", isDirectory: true), name: "Lantern") }

    package init(root: URL, kinds: Set<SaveKind>) throws {
        try self.init(root: root, kinds: kinds, separatesDeviceSave: kinds.count > 1)
    }

    package init(root: URL, kinds: Set<SaveKind>, separatesDeviceSave: Bool) throws {
        self.root = root
        let entries = [PartList.Entry(path: "game", chunk: "port", form: .archive)]
        let made = root.appendingPathComponent("made/macnative", isDirectory: true), contents = made.appendingPathComponent("Game.app/Contents", isDirectory: true)
        try Self.install(Data(Self.script.utf8), at: contents.appendingPathComponent("MacOS/lantern"), runs: true)
        try Self.install(PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "lantern"], format: .xml, options: 0), at: contents.appendingPathComponent("Info.plist"))
        try MacNativePort(dataFolder: "Lantern", separatesDeviceSave: separatesDeviceSave).write(to: made)
        try Self.install(Self.control(kinds), at: made.appendingPathComponent(MacNativePort.control))
        let chunk = root.appendingPathComponent("made/port.tar")
        try FolderArchive.write(made, to: chunk)
        let manifest = ArtifactManifest(engine: .macNative, engineCommit: "2a0dc186", title: Self.title, gameBuild: "lantern-1", buildKey: "key", chunks: [], engineData: try PartList(entries: entries).engineData())
        build = InstalledBuild(request: "request-1", artifact: manifest, files: ["port": chunk], folder: root.appendingPathComponent("installs/macnative", isDirectory: true))
        try PartList(entries: entries).lay(build, in: build.folder)
    }

    package func runtime(beside nxnative: NxnativeRuntime, pace: SessionPace) -> any EngineRuntime { runtime(saves: nxnative.saves, keeper: KeeperProgram.standIn(in: root), pace: pace) }

    package func runtime(saves: any SharedSaves, quiet: TimeInterval = pace.quiet) -> GameAppRuntime {
        var pace = Self.pace
        pace.quiet = quiet
        return runtime(saves: saves, keeper: KeptHere(GameKeeper(engine, root: places, saves: saves), saves: saves), pace: pace)
    }

    private var engine: MacNativeEngine { MacNativeEngine(screenshots: root.appendingPathComponent("Pictures/Potoo", isDirectory: true)) }

    private func runtime(saves: any SharedSaves, keeper: any SessionKeeper, pace: SessionPace) -> GameAppRuntime {
        GameAppRuntime(engine, root: places, saves: saves, keeper: keeper, launcher: ChildGames(), pace: pace)
    }
}
