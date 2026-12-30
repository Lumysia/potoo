import EngineReleases
import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooPSP
@testable import PSPBuild

struct FakeRelease {
    static let commit = "0123456789abcdef0123456789abcdef01234567"

    private static let files = [
        "host/potoo-reader": """
        #!/bin/sh
        if [ "$1" = --unpack ]; then mkdir -p "$3/data" && cp "$2" "$3/data/file"; grep -q packed "$2" && cp "$2" "$3/EBOOT.PBP"; exit 0; fi
        grep -q damaged "$1" && exit 1
        echo picture | tee "$2/icon.png" > "$2/picture.png"
        cat "$1"
        """,
        "ios/PPSSPP.framework/PPSSPP": "for iPhone",
        "mac/PPSSPP.app/Contents/MacOS/PPSSPP": "for Mac",
        "assets/font.zim": "letters",
    ]

    let root = FileManager.default.temporaryDirectory.appending(path: "psp-\(UUID().uuidString)", directoryHint: .isDirectory)
    let builder: PSPBuilder

    init() async throws {
        let made = root.appending(path: "made")
        for (path, text) in Self.files {
            let file = made.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let archive = root.appending(path: "potoo-ppsspp.tar.gz")
        _ = try await Tool.output("/usr/bin/env", ["tar", "-czf", archive.path, "-C", made.path, "."], environment: PSPConfig.environment)
        builder = PSPBuilder(config: PSPConfig(releases: [Self.commit: Download(url: archive.absoluteString, sha256: try .sha256(ofFile: archive))]), root: root.appending(path: "output"))
    }

    /// A file the stand-in reader describes with the text in it.
    func file(_ name: String, _ says: String) throws -> PackageSource {
        let folder = root.appending(path: "packages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try Data(says.utf8).write(to: file)
        return PackageSource(url: file, format: builder.packageFormats.format(of: name) ?? .pspDisc)
    }

    func describe(_ files: [PackageSource]) async throws -> [SourceDescription?] {
        try await builder.describe(files, at: Self.commit, control: root.appending(path: "control"))
    }

    func job(_ title: TitleID, for platform: Platform, base: Digest = "sha256:00112233445566778899aabbccddeeff0123") -> EngineJob {
        let manifest = BuildManifest(title: title, engine: .ppsspp, engineCommit: Self.commit, target: BuildTarget(platform: platform, minimumOS: OSVersion(26)), base: base)
        return EngineJob(manifest: manifest, buildKey: "key", workFolder: root.appending(path: "work"), outputFolder: root.appending(path: "out"), packageFolder: root.appending(path: "packages"), codeMods: [])
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
