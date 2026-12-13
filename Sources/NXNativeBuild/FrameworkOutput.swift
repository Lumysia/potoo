import Foundation
import PotooBuildHost
import PotooInterface

/// How a game framework build's folder (`--platform ios-framework -o <folder>`) becomes chunks:
/// each large file is a chunk of its own, each folder is packed as one archive, and the layout
/// tells the runtime where every chunk goes.
struct FrameworkOutput {
    static let framework = "DmGame.framework"

    let folder: URL
    let archives: URL

    func parts() throws(Reason) -> [EnginePart] {
        var parts: [EnginePart] = []
        parts.append(try archive(Self.framework, role: .code))
        for (name, isFolder) in try children("shaders") {
            parts.append(isFolder ? try archive("shaders/\(name)", role: .shaderLibrary) : file("shaders/\(name)", role: .shaderLibrary))
        }
        for (name, isFolder) in try children("pipelines") {
            let gpu = (name as NSString).deletingPathExtension
            parts.append(isFolder ? try archive("pipelines/\(name)", role: .pipelines, variant: gpu) : file("pipelines/\(name)", role: .pipelines, variant: gpu))
        }
        for (name, isFolder) in try children("data") {
            switch (name, isFolder) {
            case ("aoc", true):
                for (dlc, _) in try children("data/aoc") { parts.append(file("data/aoc/\(dlc)", role: .dlc)) }
            case (_, true):
                parts.append(try archive("data/\(name)", role: .gameData))
            default:
                parts.append(file("data/\(name)", role: .gameData))
            }
        }
        return parts
    }

    private func file(_ path: String, role: ChunkRole, variant: String? = nil) -> EnginePart {
        EnginePart(role: role, variant: variant, file: folder.appending(path: path), path: path)
    }

    private func archive(_ path: String, role: ChunkRole, variant: String? = nil) throws(Reason) -> EnginePart {
        let tar = archives.appending(path: path.replacingOccurrences(of: "/", with: "_") + ".tar")
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: true)
        try FolderArchive.write(folder.appending(path: path), to: tar)
        return EnginePart(role: role, variant: variant, file: tar, path: path, isArchive: true)
    }

    private func children(_ path: String) throws(Reason) -> [(String, Bool)] {
        let url = folder.appending(path: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            throw Reason.unexpected.with(["operation": "list", "folder": path])
        }
        return names.filter { !$0.hasPrefix(".") }.sorted().map { name in
            var isFolder: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.appending(path: name).path, isDirectory: &isFolder)
            return (name, isFolder.boolValue)
        }
    }
}

/// `ArtifactManifest.engineData` of an nxnative build: where each chunk goes in the build's
/// folder, and whether it is a file or an archive to unpack there.
struct BuildLayout: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var path: String
        var digest: Digest
        var unpack: Bool
    }

    var entries: [Entry]
}

private extension FileManager {
    func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws(Reason) {
        do {
            try createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: nil)
        } catch {
            throw Reason.unexpected.with(["operation": "mkdir", "error": String(describing: error)])
        }
    }
}
