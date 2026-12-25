import Foundation
import PotooBuildHost
import PotooGameApps
import PotooGameAppsSupport
import PotooInterface
import PotooNxnative
@testable import PotooS2Arm

/// An installed game whose program is a shell script that reads and keeps saves the way the engine
/// does.
struct FakeGame {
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
        device:*) printf '%s' "${step#device:}" > "$store/0000000000000002/0/progress.sav" ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        exit:*) exit "${step#exit:}" ;;
      esac
    done
    """

    static let pace = SessionPace(look: .milliseconds(20), quiet: 0.1, beat: 0.05, shown: 60)
    static let title: TitleID = "0100000000010000"

    let root: URL
    let saves = ShelfOfSaves()
    let build: InstalledBuild
    var tools: URL { build.folder.appendingPathComponent("engine/S2ArmGame.app/Contents/MacOS", isDirectory: true) }
    var home: S2ArmHome { S2ArmHome(title: root.appendingPathComponent("engine/titles/\(Self.title.rawValue)", isDirectory: true)) }

    init(kinds: Set<SaveKind> = [.player]) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-s2arm-\(UUID().uuidString)", isDirectory: true)
        let made = root.appendingPathComponent("made", isDirectory: true)
        let program = made.appendingPathComponent("engine/Contents/MacOS/s2arm-host")
        var control = Data(count: 0x4000)
        control.replaceSubrange(0..<7, with: Data("Lantern".utf8))
        for (kind, offset) in [(SaveKind.player, 0x3080), (.device, 0x3090)] where kinds.contains(kind) { control[offset + 1] = 1 }
        for (name, data) in [("engine/Contents/MacOS/s2arm-host", Data(Self.script.utf8)), ("game/ctl/control.nacp", control), ("game/exefs/main", Data("NSO0".utf8)), ("shaders/a.metallib", Data("a".utf8))] {
            let file = made.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        var files: [Digest: URL] = [:], entries: [NxnativeArtifact.Entry] = []
        for (name, path) in [("engine", S2ArmGame.app), ("game", S2ArmGame.game), ("shaders", "\(S2ArmGame.game)/shaders")] {
            let chunk = root.appendingPathComponent("\(name).tar")
            try FolderArchive.write(made.appendingPathComponent(name, isDirectory: true), to: chunk)
            files[Digest(name)] = chunk
            entries.append(NxnativeArtifact.Entry(path: path, chunk: Digest(name), form: .archive))
        }
        let manifest = ArtifactManifest(engine: .s2arm, engineCommit: "56915d99", title: Self.title, gameBuild: "lantern-1", buildKey: "key", chunks: [], engineData: try NxnativeArtifact(entries: entries).engineData())
        build = InstalledBuild(request: "request-1", artifact: manifest, files: files, folder: root.appendingPathComponent("installs/lantern", isDirectory: true))
        try Placement.lay(entries, of: build, in: build.folder)
        if kinds == [.device] { mark("device") }
    }

    func runtime() -> GameAppRuntime {
        GameAppRuntime(S2ArmEngine(), root: root.appendingPathComponent("engine", isDirectory: true), saves: saves, pace: Self.pace)
    }

    func play(_ steps: String, users: [UserSlot: SessionUser] = [.primary: SessionUser(name: "Ana")], during event: (EngineEvent, any EngineSession) async throws -> Void = { _, _ in }) async throws -> [EngineEvent] {
        try? FileManager.default.removeItem(at: tools.appendingPathComponent("loaded"))
        try Data(steps.utf8).write(to: tools.appendingPathComponent("steps"))
        let runtime = runtime()
        let session = try await runtime.start(SessionPlan(build: build, userSlot: .primary, users: users, saves: .localOnly))
        var events: [EngineEvent] = []
        for await told in session.events() {
            events.append(told)
            try await event(told, session)
        }
        return withExtendedLifetime(runtime) { events }
    }

    func mark(_ name: String) {
        _ = FileManager.default.createFile(atPath: tools.appendingPathComponent(name).path, contents: nil)
    }

    func read(_ name: String) -> String? {
        try? String(contentsOf: tools.appendingPathComponent(name), encoding: .utf8)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
