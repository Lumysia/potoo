import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooTribesPad

/// One version of the port, unpacked.
struct TribesPadSource {
    private struct Manifest: Decodable {
        struct File: Decodable {
            var name: String
            var sha256: String
            var bytes: Int64
        }

        var files: [File]
    }

    /// What the port says its build needs.
    private struct Needs: Decodable {
        struct Requirements: Decodable { var tools: [Tool] }
        struct Tool: Decodable { var name: String }

        var requirements: Requirements
    }

    private static let installer = "tribes2gsi.exe"
    /// What the port's script finds by name, with the Homebrew package each comes from.
    private static let tools: KeyValuePairs = ["bin/cmake": "cmake", "bin/ninja": "ninja", "bin/7zz": "sevenzip", "bin/zstd": "zstd"]
    static let icon = "port/apple/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

    let folder: URL

    var app: URL { folder.appending(path: "generated/macos-engine-hw/\(TribesPadGame.app)", directoryHint: .isDirectory) }

    /// The copy a build is made in and which goes with it, several gigabytes by then. A host builds one game at a time.
    var work: TribesPadSource { TribesPadSource(folder: folder.deletingLastPathComponent().appending(path: "work", directoryHint: .isDirectory)) }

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
        guard let file = try read(Manifest.self, in: "inputs-manifest.json").files.first(where: { $0.name == Self.installer }) else { throw Reason.malformed.with(["file": "inputs-manifest.json"]) }
        return file
    }

    private func read<Facts: Decodable>(_ facts: Facts.Type, in file: String) throws(Reason) -> Facts {
        guard let data = try? Data(contentsOf: folder.appending(path: file)), let read = try? JSONDecoder().decode(facts, from: data) else { throw Reason.malformed.with(["file": file]) }
        return read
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

    /// The Homebrew packages this Mac still needs. The port asks for one exact version of its compiler and names it by its whole path.
    func missingTools(in homebrew: String) throws(Reason) -> [String] {
        let named = "\(TribesPadConfig.homebrew)/Cellar/"
        let exact = try read(Needs.self, in: "padmint.json").requirements.tools.filter { $0.name.hasPrefix(named) }.map { String($0.name.dropFirst(named.count)) }
        let tools = exact.map { ("Cellar/\($0)", String($0.prefix { $0 != "/" })) } + Self.tools.map { ($0.key, $0.value) }
        return tools.filter { !FileManager.default.isExecutableFile(atPath: "\(homebrew)/\($0.0)") }.map(\.1)
    }

    static func verdict(on xcode: String) -> XcodeVerdict {
        XcodeVerdict(fits: Int(xcode.prefix { $0 != "." }) ?? 0 >= 26, isTested: xcode == "26.3", needs: "26")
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
}
