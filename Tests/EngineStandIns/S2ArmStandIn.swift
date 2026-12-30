import Foundation
import PotooBuildHost
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooParts
@testable import PotooS2Arm

package struct S2ArmStandIn: StandIn {
    static let script = """
    #!/bin/sh
    here="$(dirname "$0")"; env | sort > "$here/env"; echo "$1" > "$here/argument"
    store="$S2A_RYU_DATA/bis/user/save"; next=1
    bytes() { left=$1; while [ -n "$left" ]; do rest=${left%??}; printf "\\\\$(printf '%03o' "0x${left#"$rest"}")"; left=$rest; done; }
    take() {
      if [ -f "$here/refuse" ]; then echo no > "$S2A_RYU_DATA/savedata-problem-$3.txt"; return; fi
      made="$store/000000000000000$next"; next=$((next+1)); mkdir -p "$made/0"
      { bytes 0100000000010000; bytes "${3%????????????????}"; bytes "${3#????????????????}"; printf '\\000\\000\\000\\000\\000\\000\\000\\000'; printf "$2"; } > "$made/ExtraData0"
      [ -d "$1" ] && cp -R "$1/." "$made/0/"; cat "$made/0/progress.sav" >> "$here/loaded" 2>/dev/null
    }
    on() { sed 's|^[^/]*/||' "$S2A_CHEATS_DIR/enabled.txt" 2>/dev/null; }
    none=00000000000000000000000000000000
    if [ -f "$here/device" ]; then take "$S2A_SAVE_FOLDER/save" '\\003' $none
    else
      take "$S2A_SAVE_FOLDER/save" '\\001' "$S2A_PLAYER_USER"
      [ -d "$S2A_SAVE_FOLDER/save_device" ] && take "$S2A_SAVE_FOLDER/save_device" '\\003' $none
    fi
    for step in $(cat "$here/steps"); do
      case $step in
        frame) echo "[起局] nnMain → 首帧上屏（游戏自身加载） +2963.2 ms" >&2 ;;
        save:*) printf '%s' "${step#save:}" > "$store/0000000000000001/0/progress.sav" ;;
        device:*) [ -d "$store/0000000000000002" ] || take "" '\\003' $none; printf '%s' "${step#device:}" > "$store/0000000000000002/0/progress.sav" ;;
        go:*) while [ ! -f "$here/${step#go:}" ]; do \(testIsThere) || exit 0; sleep 0.02; done ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        mod) for from in "$S2A_MODS_DIR"/*/romfs; do if [ -f "$from/shared.txt" ] && [ ! -L "$from" ]; then cat "$from/shared.txt" > "$here/mod"; fi; done ;;
        cheats) on > "$here/cheats" ;;
        cheat:*) i=0; while [ $i -lt 400 ]; do if on | grep -qx "${step#cheat:}"; then echo "${step#cheat:}" > "$here/turned"; break; fi; sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        crash) exit 134 ;;
        exit:0) echo "[s2a] 优雅退出完成（0.012 秒）" >&2; exit 0 ;;
        exit:*) exit "${step#exit:}" ;;
      esac
    done
    """

    package let root: URL
    package let saves = ShelfOfSaves()
    package let build: InstalledBuild
    package var program: URL { build.folder.appendingPathComponent("engine/S2ArmGame.app/Contents/MacOS/s2arm-host") }
    private var places: URL { root.appendingPathComponent("engine/s2arm", isDirectory: true) }
    var home: S2ArmHome { S2ArmHome(title: places.appendingPathComponent("titles/\(Self.title.rawValue)", isDirectory: true)) }

    package init(root: URL, kinds: Set<SaveKind>) throws {
        self.root = root
        let made = root.appendingPathComponent("made/s2arm", isDirectory: true)
        try Self.install(Data(Self.script.utf8), at: made.appendingPathComponent("engine/Contents/MacOS/s2arm-host"), runs: true)
        for (name, data) in [("game/ctl/control.nacp", Self.control(kinds)), ("game/exefs/main", Data("NSO0".utf8)), ("shaders/a.metallib", Data("a".utf8))] {
            try Self.install(data, at: made.appendingPathComponent(name))
        }
        var files: [Digest: URL] = [:], entries: [PartList.Entry] = []
        for (name, path) in [("engine", S2ArmGame.app), ("game", S2ArmGame.game), ("shaders", "\(S2ArmGame.game)/shaders")] {
            let chunk = made.appendingPathComponent("\(name).tar")
            try FolderArchive.write(made.appendingPathComponent(name, isDirectory: true), to: chunk)
            files[Digest(name)] = chunk
            entries.append(PartList.Entry(path: path, chunk: Digest(name), form: .archive))
        }
        let manifest = ArtifactManifest(engine: .s2arm, engineCommit: "56915d99", title: Self.title, gameBuild: "lantern-1", buildKey: "key", chunks: [], engineData: try PartList(entries: entries).engineData())
        build = InstalledBuild(request: "request-1", artifact: manifest, files: files, folder: root.appendingPathComponent("installs/s2arm", isDirectory: true))
        try PartList(entries: entries).lay(build, in: build.folder)
        if kinds == [.device] { mark(.device) }
    }

    package func runtime(beside nxnative: NxnativeRuntime, pace: SessionPace) -> any EngineRuntime { runtime(saves: nxnative.saves, keeper: KeeperProgram.standIn(in: root), pace: pace) }

    package func runtime(saves: any SharedSaves) -> GameAppRuntime {
        runtime(saves: saves, keeper: KeptHere(GameKeeper(S2ArmEngine(), root: places, saves: saves), saves: saves))
    }

    private func runtime(saves: any SharedSaves, keeper: any SessionKeeper, pace: SessionPace = pace) -> GameAppRuntime {
        GameAppRuntime(S2ArmEngine(), root: places, saves: saves, keeper: keeper, launcher: ChildGames(), pace: pace)
    }
}
