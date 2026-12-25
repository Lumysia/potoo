import Foundation
import PotooBuildHost
import PotooInterface
@testable import S2ArmBuild

/// An app laid out as the engine's release is, whose tools answer from what the test's files hold.
struct FakeRelease {
    static let title: TitleID = "0100000000010000"
    static let commit = "0123456789abcdef0123456789abcdef01234567"

    private static let files: [String: String] = [
        "Engine/engine.json": #"{"schema": 1, "commit": "\#(commit)"}"#,
        "Engine/Binaries/S2ArmGame.app/Contents/MacOS/s2arm-host": "#!/bin/sh\n",
        "Engine/Binaries/Reader/nx_unpack": """
        #!/bin/bash
        [ "$2" = --inspect ] || exit 2
        read -r kind title version isa < "$3"
        case $kind in base | update) ;; busy) exit 1 ;; *) echo "could not be decrypted" >&2; exit 3 ;; esac
        mkdir -p "$4"
        echo jpeg > "$4/$title.jpg"
        printf '{"schema": 1, "packages": [{"titleId": "%s", "baseId": "0100000000010000", "version": %s, "type": "%s", "display": "2.0", "names": {"en": "Lantern", "ja": "灯"}, "icon": "%s", "guestIsa": "%s", "guestAddressSpace": 3}]}' "$title" "$version" "$kind" "$4/$title.jpg" "$isa"
        """,
        "Engine/pack/oneclick/oneclick.sh": #"""
        packages=$1
        while [ $# -gt 0 ]; do case $1 in --out) out=$2 ;; --events) events=$2 ;; --title-id) title=$2 ;; esac; shift; done
        : > "$events"
        ev() { echo "$1" >> "$events"; }
        echo "for a person"
        [ "$S2A_PACK_PLAT" = macos ] && [ ! -e "$out/logs" ] && [ "$title" = 0100000000010000 ] || exit 2
        ev '{"ev":"stage","t":1,"k":1,"n":2,"name":"认游戏"}'
        if ! grep -q base "$packages"/*; then
          ev '{"ev":"stage_end","t":1,"name":"认游戏","ok":false,"elapsed":0}'
          ev '{"ev":"result","t":1,"ok":false,"msg":"the game itself is missing"}'
          exit 1
        fi
        root="$out/roots/lantern@1"
        mkdir -p "$out/logs" "$out/extract/aoc/1" "$root"/{exefs,pkg,extract/s2x,shaders/direct/pipelines,ctl} "$S2A_DIRECT_CACHE"
        echo dlc > "$out/extract/aoc/1/data"
        ln -s "$out/extract/aoc" "$root/aoc"
        { printf NSO0; head -c 60 /dev/zero; printf '\001\253'; head -c 14 /dev/zero; echo code; } > "$root/exefs/main"
        echo library > "$root/shaders/direct/keys.tsv"
        echo pipeline > "$root/shaders/direct/pipelines/p1.mtl4archive"
        touch "$root/.root_src" "$root/aoc.log" "$root/pkg/app.ipa"
        truncate -s 64M "$root/romfs.std"
        echo "$root" > "$out/logs/mac_root.txt"
        ev '{"ev":"result","t":3,"ok":true}'
        """#,
    ]

    let root = FileManager.default.temporaryDirectory.appending(path: "s2arm-\(UUID().uuidString)", directoryHint: .isDirectory)
    let builder: S2ArmBuilder

    init(sha256: Digest? = nil) throws {
        let image = root.appending(path: "S2Arm.dmg")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("image".utf8).write(to: image)
        let release = S2ArmConfig.Release(url: image.absoluteString, sha256: sha256 ?? .sha256(of: Data("image".utf8)))
        builder = S2ArmBuilder(config: S2ArmConfig(keys: "/keys", releases: [Self.commit: release]), root: root.appending(path: "output")) { _, app throws(Reason) in
            do {
                try Self.lay(app.appending(path: "Contents/Resources"))
            } catch {
                throw Reason(error)
            }
        }
    }

    private static func lay(_ resources: URL) throws {
        for (path, text) in files {
            let file = resources.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let tools = resources.appending(path: "Runtime/bin")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: tools.appending(path: "bash"), withDestinationURL: URL(filePath: "/bin/bash"))
    }

    func file(_ name: String, _ text: String) throws -> URL {
        let folder = root.appending(path: "packages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    func job() -> EngineJob {
        let manifest = BuildManifest(title: Self.title, engine: S2ArmBuilder.id, engineCommit: Self.commit, target: BuildTarget(platform: .macOS, minimumOS: OSVersion(15)), base: "base")
        return EngineJob(manifest: manifest, buildKey: "key", workFolder: root.appending(path: "work"), outputFolder: root.appending(path: "made"), packageFolder: root.appending(path: "packages"), codeMods: [])
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
