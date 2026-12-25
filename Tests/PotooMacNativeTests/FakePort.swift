import Foundation
import PotooBuildHost
import PotooInterface
import PotooNxnative
@testable import PotooMacNative

/// An installed port whose launcher is a shell script doing what the plan's steps say.
struct FakePort {
    static let script = """
    #!/bin/sh
    data="$HOME/Library/Application Support/MacNativeGames/Lantern"; logs="$HOME/Library/Logs/MacNativeGames"
    here="$(dirname "$0")"; env | sort > "$here/env"
    user=$(grep '^\\*' "$data/profile/users.txt" | cut -c2-33); save="$data/profile/save/$user"
    mkdir -p "$save"; cat "$save/progress.sav" > "$here/loaded" 2>/dev/null
    for step in $(cat "$here/steps"); do
      case $step in
        frame) echo "[boot] 0.2 first presented frame" >> "$logs/lantern.log" ;;
        save:*) printf '%s' "${step#save:}" > "$save/progress.sav" ;;
        go:*) while [ ! -f "$here/${step#go:}" ]; do sleep 0.02; done ;;
        wait) i=0; while [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done ;;
        kill) kill -9 $$ ;;
        exit:*) echo "2026 lantern[$$] [exit] exit-test (code ${step#exit:}): asked" >> "$logs/exits.log"; exit "${step#exit:}" ;;
      esac
    done
    """

    static let pace = SessionPace(look: .milliseconds(20), quiet: 0.1, beat: 0.05, shown: 60)
    static let title: TitleID = "0100000000010000"

    let root: URL
    let saves = ShelfOfSaves()
    let build: InstalledBuild
    var tools: URL { build.folder.appendingPathComponent("game/Game.app/Contents/MacOS", isDirectory: true) }
    var home: GameHome { GameHome(title: root.appendingPathComponent("engine/titles/\(Self.title.rawValue)", isDirectory: true), dataFolder: "Lantern") }

    init(control: [Int] = [0x3080], separatesDeviceSave: Bool = false) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-macnative-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("installs/lantern", isDirectory: true)
        let entries = [NxnativeArtifact.Entry(path: "game", chunk: "port", form: .archive)]
        let made = root.appendingPathComponent("made", isDirectory: true), contents = made.appendingPathComponent("Game.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let launcher = contents.appendingPathComponent("MacOS/lantern")
        try Data(Self.script.utf8).write(to: launcher)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "lantern"], format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try MacNativePort(dataFolder: "Lantern", separatesDeviceSave: separatesDeviceSave).write(to: made)
        var nacp = Data(count: 0x4000)
        for offset in control { nacp[offset + 1] = 1 }
        try nacp.write(to: made.appendingPathComponent(MacNativePort.control))
        let chunk = root.appendingPathComponent("port.tar")
        try FolderArchive.write(made, to: chunk)
        let manifest = ArtifactManifest(engine: .macNative, engineCommit: "2a0dc186", title: Self.title, gameBuild: "lantern-1", buildKey: "key", chunks: [], engineData: try NxnativeArtifact(entries: entries).engineData())
        build = InstalledBuild(request: "request-1", artifact: manifest, files: ["port": chunk], folder: folder)
        try Placement.lay(entries, of: build, in: folder)
    }

    func runtime() -> MacNativeRuntime {
        MacNativeRuntime(root: root.appendingPathComponent("engine", isDirectory: true), saves: saves, screenshots: root.appendingPathComponent("Pictures/Potoo", isDirectory: true), pace: Self.pace)
    }

    func plan(_ steps: String, starts: [SavePart: SaveStart]? = nil, slot: UserSlot = .primary) -> SessionPlan {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: tools.path)) ?? [] where name != "lantern" {
            try? FileManager.default.removeItem(at: tools.appendingPathComponent(name))
        }
        try? Data(steps.utf8).write(to: tools.appendingPathComponent("steps"))
        let people = [slot: PersonRef("ana")]
        let place = SaveCloudPlace(folder: root, people: people, device: people.deviceOwner.map { SaveCloudPlace.Device(owner: $0, folder: root) })
        return SessionPlan(build: build, userSlot: slot, users: [slot: SessionUser(name: "Ana")], saves: starts.map { SavePlan(starts: $0, cloud: place) } ?? .localOnly)
    }

    func play(_ plan: SessionPlan, on runtime: MacNativeRuntime? = nil, during event: (EngineEvent, any EngineSession) async throws -> Void = { _, _ in }) async throws -> [EngineEvent] {
        let runtime = runtime ?? self.runtime()
        let session = try await runtime.start(plan)
        var events: [EngineEvent] = []
        for await told in session.events() {
            events.append(told)
            try await event(told, session)
        }
        return withExtendedLifetime(runtime) { events }
    }

    func go(_ name: String) {
        _ = FileManager.default.createFile(atPath: tools.appendingPathComponent(name).path, contents: nil)
    }

    func read(_ name: String) -> String? {
        try? String(contentsOf: tools.appendingPathComponent(name), encoding: .utf8)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

extension [EngineEvent] {
    var commits: [SaveCommit] {
        compactMap { if case .saveCommitted(let commit) = $0 { commit } else { nil } }
    }

    var isPlayable: Bool {
        contains { if case .playable = $0 { true } else { false } }
    }

    var outcome: SessionOutcome? {
        guard case .ended(let outcome, _)? = last else { return nil }
        return outcome
    }
}
