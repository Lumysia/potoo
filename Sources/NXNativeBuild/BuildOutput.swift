import Foundation
import PotooBuildHost
import PotooInterface

/// How a build's output folder becomes chunks: each large file is a chunk of its own, each
/// folder is packed as one archive, and the layout tells the runtime where every chunk goes. The
/// placed folder looks the same on every platform: the code bundle, `shaders/`, `pipelines/`, `data/`.
struct BuildOutput {
    /// Where nxnative leaves each part in its output folder for one platform.
    struct Layout {
        var code: String
        var infoPlist: String
        var shaders: String
        var data: String
        var pipelines: String?
    }

    /// `--platform ios-framework -o <folder>` (nxnative docs/frontends.md, "A game framework on iOS").
    static let framework = Layout(code: "DmGame.framework", infoPlist: "DmGame.framework/Info.plist", shaders: "shaders", data: "data", pipelines: "pipelines")
    /// `--platform mac-app --romfs separate --shaders separate -o <folder>/Game.app` ("A Mac app without its game files").
    static let macApp = Layout(code: "Game.app", infoPlist: "Game.app/Contents/Info.plist", shaders: "Game.shaders", data: "Game.data", pipelines: nil)
    static let layouts = [framework, macApp]
    static let nvnShaderLibraries = "shaders/b-"

    let folder: URL
    let layout: Layout
    let archives: URL

    var code: URL { folder.appending(path: layout.code) }

    func parts() throws(Reason) -> [EnginePart] {
        var parts: [EnginePart] = []
        parts.append(try archive(layout.code, as: layout.code, role: .code))
        for (name, isFolder) in try children(layout.shaders) {
            parts.append(try part("\(layout.shaders)/\(name)", as: "shaders/\(name)", isFolder: isFolder, role: .shaderLibrary))
        }
        for (name, isFolder) in try children(layout.data) {
            if name == "aoc", isFolder {
                for (dlc, _) in try children("\(layout.data)/aoc") { parts.append(file("\(layout.data)/aoc/\(dlc)", as: "data/aoc/\(dlc)", role: .dlc)) }
            } else {
                parts.append(try part("\(layout.data)/\(name)", as: "data/\(name)", isFolder: isFolder, role: .gameData))
            }
        }
        return parts
    }

    /// The pipeline archive a `--gpu <architecture>` build left in its pipelines folder, as the chunk for that architecture.
    func pipelines(for architecture: String) throws(Reason) -> EnginePart {
        guard let folder = layout.pipelines else { throw Reason.unsupported.with(["pipelines": architecture]) }
        let made = try children(folder)
        guard made.count == 1, let (name, isFolder) = made.first else {
            throw Reason.notFound.with(["pipelines": architecture, "found": "\(made.count)"])
        }
        return try part("\(folder)/\(name)", as: "pipelines/\(name)", isFolder: isFolder, role: .pipelines, variant: architecture)
    }

    private func part(_ source: String, as path: String, isFolder: Bool, role: ChunkRole, variant: String? = nil) throws(Reason) -> EnginePart {
        isFolder ? try archive(source, as: path, role: role, variant: variant) : file(source, as: path, role: role, variant: variant)
    }

    private func file(_ source: String, as path: String, role: ChunkRole, variant: String? = nil) -> EnginePart {
        EnginePart(role: role, variant: variant, file: folder.appending(path: source), path: path)
    }

    private func archive(_ source: String, as path: String, role: ChunkRole, variant: String? = nil) throws(Reason) -> EnginePart {
        let tar = archives.appending(path: path.replacingOccurrences(of: "/", with: "_") + ".tar")
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: true)
        try FolderArchive.write(folder.appending(path: source), to: tar)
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

private extension FileManager {
    func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws(Reason) {
        do {
            try createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: nil)
        } catch {
            throw Reason.unexpected.with(["operation": "mkdir", "error": String(describing: error)])
        }
    }
}
