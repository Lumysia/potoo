import Foundation
import PotooInterface

/// A console game's mods as people share them: a folder per mod with the game files it replaces
/// under `romfs` and its code under `exefs`, the layout the console's own loader and the
/// emulators read. Code patches name the module build they were made for.
public struct ConsoleMods: ModLayout {
    public init() {}

    public func mods(in folder: URL) -> [FoundMod] {
        var found: [FoundMod] = []
        collect(folder, under: folder, into: &found)
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func contents(of mod: URL) -> ModContents {
        var parts: [ModContents.Part] = []
        let children = Self.children(of: mod)
        if let files = children.first(where: { $0.isFolder && $0.name.lowercased() == Self.files }) {
            parts.append(ModContents.Part(kind: .resourceMod, locations: [files.url], replaces: Self.paths(under: files.url)))
        }
        let code = children.first { $0.isFolder && $0.name.lowercased() == Self.code }
        let inCode = code.map { Self.children(of: $0.url) } ?? []
        let patches = (inCode + children).filter { !$0.isFolder && Self.patchExtensions.contains($0.url.pathExtension.lowercased()) }
        if !patches.isEmpty {
            parts.append(ModContents.Part(kind: .codePatch, locations: patches.map(\.url)))
        }
        if let code, inCode.contains(where: { !$0.isFolder && Self.isModule($0.name) }) {
            parts.append(ModContents.Part(kind: .codePlugin, locations: [code.url]))
        }
        return ModContents(parts: parts, builds: Self.unique(patches.compactMap { Self.build(of: $0.url) }))
    }

    private func collect(_ folder: URL, under root: URL, into found: inout [FoundMod]) {
        let children = Self.children(of: folder)
        let isMod = children.contains { child in
            child.isFolder ? [Self.files, Self.code].contains(child.name.lowercased()) : Self.patchExtensions.contains(child.url.pathExtension.lowercased())
        }
        if isMod {
            found.append(FoundMod(name: Self.name(of: folder, under: root), folder: folder, title: Self.title(of: folder, under: root)))
            return
        }
        for child in children where child.isFolder {
            collect(child.url, under: root, into: &found)
        }
    }

    private static let files = "romfs"
    private static let code = "exefs"
    private static let patchExtensions: Set<String> = ["ips", "pchtxt"]
    private static let layoutFolders: Set<String> = ["atmosphere", "contents", "titles", "exefs_patches", "mods"]
    private static let fixedModules: Set<String> = ["main", "main.npdm", "sdk", "rtld"]

    private struct Child {
        var url: URL
        var name: String
        var isFolder: Bool
    }

    private static func children(of folder: URL) -> [Child] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> Child? in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isSymbolicLink != true else { return nil }
            return Child(url: url, name: url.lastPathComponent, isFolder: values?.isDirectory == true)
        }.sorted { $0.name < $1.name }
    }

    private static func paths(under folder: URL, prefix: String = "") -> Set<String> {
        var paths: Set<String> = []
        for child in children(of: folder) {
            if child.isFolder {
                paths.formUnion(Self.paths(under: child.url, prefix: prefix + child.name + "/"))
            } else {
                paths.insert(prefix + child.name)
            }
        }
        return paths
    }

    private static func isModule(_ name: String) -> Bool {
        let name = name.lowercased()
        if fixedModules.contains(name) { return true }
        guard name.hasPrefix("subsdk") else { return false }
        let number = name.dropFirst(6)
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }

    private static func isTitle(_ name: String) -> Bool {
        name.count == 16 && name.allSatisfy(\.isHexDigit)
    }

    private static func isBuild(_ name: String) -> Bool {
        name.count >= 16 && name.allSatisfy(\.isHexDigit)
    }

    private static func ancestors(of folder: URL, under root: URL) -> [String] {
        let inside = folder.standardizedFileURL.pathComponents.dropFirst(root.standardizedFileURL.pathComponents.count)
        return [root.lastPathComponent] + inside
    }

    private static func name(of folder: URL, under root: URL) -> String {
        let names = ancestors(of: folder, under: root)
        return names.last { !isTitle($0) && !layoutFolders.contains($0.lowercased()) } ?? root.lastPathComponent
    }

    private static func title(of folder: URL, under root: URL) -> TitleID? {
        ancestors(of: folder, under: root).last(where: isTitle).map { TitleID($0.uppercased()) }
    }

    private static func build(of patch: URL) -> GameBuildID? {
        if patch.pathExtension.lowercased() == "ips" {
            let stem = patch.deletingPathExtension().lastPathComponent
            return isBuild(stem) ? GameBuildID(trimmed(stem)) : nil
        }
        guard let text = try? String(decoding: Data(contentsOf: patch), as: UTF8.self) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.lowercased().hasPrefix(buildLine) else { continue }
            let id = String(line.dropFirst(buildLine.count).prefix { $0.isHexDigit })
            return isBuild(id) ? GameBuildID(trimmed(id)) : nil
        }
        return nil
    }

    private static let buildLine = "@nsobid-"

    private static func trimmed(_ build: String) -> String {
        var build = build.uppercased()
        while build.count > 16, build.hasSuffix("0") { build.removeLast() }
        return build
    }

    private static func unique(_ builds: [GameBuildID]) -> [GameBuildID] {
        var seen: Set<GameBuildID> = []
        return builds.filter { seen.insert($0).inserted }
    }
}
