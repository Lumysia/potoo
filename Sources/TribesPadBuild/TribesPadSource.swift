import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooTribesPad

/// One version of the port, unpacked. It is built where it lies.
struct TribesPadSource {
    private struct Manifest: Decodable {
        struct File: Decodable {
            var name: String
            var sha256: String
            var bytes: Int64
        }

        var files: [File]
    }

    private static let installer = "tribes2gsi.exe", made = ["ref", "generated", "build", ".venv", ".home"]
    /// What the port's script looks for, with the Homebrew package each comes from.
    private static let tools: KeyValuePairs = ["opt/llvm@20/bin/clang": "llvm@20", "bin/cmake": "cmake", "bin/ninja": "ninja", "bin/7zz": "sevenzip", "bin/zstd": "zstd"]
    static let icon = "port/apple/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

    let folder: URL

    var app: URL { folder.appending(path: "generated/macos-engine-hw/\(TribesPadGame.app)", directoryHint: .isDirectory) }

    /// The home folder of the port's tools. The job's own folder can have a space in its path.
    var home: URL { folder.appending(path: ".home", directoryHint: .isDirectory) }

    /// Whether the file is the one installer the port knows. Its size is compared first, so other
    /// programs in the folder aren't read.
    func isInstaller(_ file: URL) throws(Reason) -> Bool {
        let manifest = try read()
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
        guard size == manifest.bytes else { return false }
        return try Digest.sha256(ofFile: file) == Digest("sha256:\(manifest.sha256)")
    }

    private func read() throws(Reason) -> Manifest.File {
        guard let data = try? Data(contentsOf: folder.appending(path: "inputs-manifest.json")), let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let file = manifest.files.first(where: { $0.name == Self.installer }) else { throw Reason.malformed.with(["file": "inputs-manifest.json"]) }
        return file
    }

    func description(in control: URL) throws(Reason) -> SourceDescription {
        let cover = control.appending(path: "cover.png")
        try FileManager.default.createDirectory(at: control, withIntermediateDirectories: true, reason: "control")
        try FileCloner.remove(cover)
        do {
            try FileManager.default.copyItem(at: folder.appending(path: Self.icon), to: cover)
        } catch {
            throw Reason(error)
        }
        return SourceDescription(title: TribesPadGame.title, kind: .base, version: 0, covers: ["en-US": cover], names: ["en-US": TribesPadGame.name])
    }

    static func missingTools(in homebrew: String) -> [String] {
        tools.filter { !FileManager.default.isExecutableFile(atPath: "\(homebrew)/\($0.key)") }.map(\.value)
    }

    func lay(_ installer: URL) throws(Reason) {
        let place = folder.appending(path: "ref/downloads/\(Self.installer)")
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        try FileCloner.remove(place)
        do {
            try FileManager.default.copyItem(at: installer.resolvingSymlinksInPath(), to: place)
        } catch {
            throw Reason(error)
        }
    }

    /// Frees what a build leaves, several gigabytes that nothing needs once its app is packed.
    func clean() throws(Reason) {
        for name in Self.made { try FileCloner.remove(folder.appending(path: name)) }
    }
}
