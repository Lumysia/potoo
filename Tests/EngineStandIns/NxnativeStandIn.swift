import Foundation
import PotooInterface
@testable import PotooNxnative

package struct NxnativeStandIn: StandIn {
    static let script = """
    #!/bin/sh
    here="$(dirname "$0")"; env | sort > "$here/env"; made=0; ended=
    ev() { printf '{"schema":1,"ev":"%s","t":%s,"pid":%s%s}\\n' "$1" "$(date +%s)" "$$" "$2" >> "$DM_EVENTS"; }
    end() { ended=1; ev end ",\\"outcome\\":\\"$1\\""; }
    clone() { ev snapshot ",\\"user\\":$1,\\"n\\":$2,\\"hash\\":\\"$3\\",\\"dir\\":\\"$1-$2\\""; }
    part() { if [ "$1" = 0 ]; then echo "${DM_SAVE}_device"; else echo "$DM_SAVE"; fi; }
    keep() {
      made=$((made+1)); live="$(part "$1")"; mkdir -p "$live" "$DM_SAVE_SNAPSHOTS/$1-$made"; printf '%s' "$2" > "$live/progress.sav"
      ev commit ",\\"user\\":$1,\\"n\\":$made"; cp -R "$live" "$DM_SAVE_SNAPSHOTS/$1-$made/save"; clone "$1" "$made" "$(sed -n "s/^$2 //p" "$here/digests")"
    }
    on() { cat "$DM_CHEATS"/*.enabled 2>/dev/null; }
    if [ -f "$here/device" ]; then own=0; else own=1; fi
    for user in 1 0; do cat "$(part $user)/progress.sav" >> "$here/loaded" 2>/dev/null; done
    env | grep '^DM_' | sort > "$(dirname "$DM_EVENTS")/launch.env"
    echo started > "$DM_LOG"
    trap 'end quit; exit 0' TERM
    ev start ',"title_id":"0100000000010000"'
    for step in $(cat "$here/steps"); do
      case $step in
        frame) ev frame ;;
        save:*) keep $own "${step#save:}" ;;
        device:*) keep 0 "${step#device:}" ;;
        unhashed:*) set -- $(echo "${step#unhashed:}" | tr ':' ' '); mkdir -p "$DM_SAVE_SNAPSHOTS/$1-$2/save"; printf '%s' "$3" > "$DM_SAVE_SNAPSHOTS/$1-$2/save/progress.sav"; ev commit ",\\"user\\":$1,\\"n\\":$2" ;;
        end:*) end "${step#end:}" ;;
        sleep:*) sleep "${step#sleep:}" ;;
        go:*) while [ ! -f "$here/${step#go:}" ]; do sleep 0.02; done ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        mod) (IFS=:; for from in $DM_ROMFS_OVERLAY; do if [ -f "$from/shared.txt" ]; then cat "$from/shared.txt"; break; fi; done) > "$here/mod" ;;
        cheats) on > "$here/cheats" ;;
        cheat:*) i=0; while [ $i -lt 400 ]; do if on | grep -qx "${step#cheat:}"; then echo "${step#cheat:}" > "$here/turned"; break; fi; sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        crash) end crash; exit 134 ;;
        exit:*) if [ -z "$ended" ]; then end quit; fi; exit "${step#exit:}" ;;
      esac
    done
    """

    package static let settings = """
    {"schema": 1, "game": "0100000000010000", "settings": [
     {"env": "DM_FPS_TARGET", "kind": "choice", "section": "Game", "label": "Frame rate", "note": "Smoother or steadier.", "default": "60", "options": [["30", "30 fps"], ["60", "60 fps"]], "level": "basic", "later": 1},
     {"env": "DM_RENDER_SCALE", "kind": "range", "section": "Game", "label": "Render scale", "default": "1.0", "min": 0.5, "max": 1.0, "step": 0.05},
     {"env": "DM_FPS_HOLD", "kind": "toggle", "section": "Performance", "label": "Hold frames when late", "default": "on", "on": "on", "off": "off"},
     {"env": "DM_RUMBLE_STRENGTH", "kind": "choice", "section": "Controls", "label": "Rumble strength", "default": "1", "options": [["1", "Normal"]], "needs": "DM_FPS_HOLD=on"},
     {"env": "DM_NETWORK", "kind": "toggle", "section": "Game", "label": "Network", "default": "off", "on": "lan", "off": "off", "level": "basic"},
     {"env": "DM_PSO_PREBUILD", "kind": "toggle", "section": "Performance", "label": "Pipeline prebuild", "default": "1", "on": "1", "off": "0"},
     {"env": "DM_FUTURE", "kind": "dial", "label": "A kind from a later schema", "default": "x"}
    ]}
    """

    package let root: URL
    package let build: InstalledBuild
    package let runtime: NxnativeRuntime
    package var program: URL { GameLayout(folder: build.folder).launcher }

    package init(root: URL, kinds: Set<SaveKind>) throws {
        self.root = root
        runtime = Self.runtime(in: root, keeper: Self.keptHere(in: root))
        let folder = root.appendingPathComponent("installs/nxnative", isDirectory: true), layout = GameLayout(folder: folder)
        try FileManager.default.createDirectory(at: layout.data.appendingPathComponent("romfs"), withIntermediateDirectories: true)
        try Self.install(Data(Self.script.utf8), at: layout.launcher, runs: true)
        try Self.install(Data(Self.settings.utf8), at: layout.launcherList)
        try Self.install(Self.control(kinds), at: layout.control)
        let artifact = ArtifactManifest(engine: .nxnative, engineCommit: "4660126b", title: Self.title, gameBuild: "lantern-1", buildKey: "key", chunks: [])
        build = InstalledBuild(request: "request-1", artifact: artifact, files: [:], folder: folder)
        if kinds == [.device] { mark(.device) }
    }

    package static func places(in root: URL) -> NxnativePlaces {
        NxnativePlaces(root: root.appendingPathComponent("engine", isDirectory: true), caches: root.appendingPathComponent("caches", isDirectory: true), screenshots: root.appendingPathComponent("screenshots", isDirectory: true))
    }

    package static func store(at places: NxnativePlaces) -> NxnativeRuntime {
        NxnativeRuntime(places: places, starter: KeptStarter(keeper: nil), saves: saves(at: places))
    }

    package static func runtime(in root: URL, keeper: any SessionKeeper, pace: SessionPace = pace) -> NxnativeRuntime {
        let places = places(in: root)
        return NxnativeRuntime(places: places, starter: KeptStarter(keeper: keeper), pace: pace, saves: saves(at: places))
    }

    static func keptHere(in root: URL) -> KeptHere {
        KeptHere(NxnativeGames(), saves: store(at: places(in: root)))
    }

    /// What the store makes of a save with this text.
    package static func digest(of text: String) throws -> Digest {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-digest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try install(Data(text.utf8), at: root.appendingPathComponent("save/\(ShelfOfSaves.file)"))
        guard let digest = try saves(at: places(in: root)).hash(of: root.appendingPathComponent("save", isDirectory: true)) else { throw Reason.notFound }
        return Digest(digest)
    }

    private static func saves(at places: NxnativePlaces) -> any SaveCalls {
        #if canImport(Darwin)
        platformSaveCalls(places)
        #else
        FolderSaves(places: places)
        #endif
    }

    package func runtime(beside nxnative: NxnativeRuntime, pace: SessionPace) -> any EngineRuntime { nxnative }
}
