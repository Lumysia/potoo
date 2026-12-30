import Foundation
import PotooInterface

/// PSP mods are texture packs: a folder with the list PPSSPP reads, or with pictures alone in one named after
/// the game's disc.
public struct PSPMods: ModLayout {
    private static let list = "textures.ini"
    private static let pictures: Set<String> = ["png", "zim", "dds", "ktx2", "basis"]
    private static let memoryStick: Set<String> = ["psp", "textures"]

    public init() {}

    public var nothingFound: Reason { .noTexturePackFound }

    public func mods(in folder: URL) -> [FoundMod] {
        var found: [FoundMod] = []
        collect(folder, path: [folder.lastPathComponent], into: &found)
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A game takes one pack, so every pack brings the list, even one that has none of its own.
    public func contents(of mod: URL) -> ModContents {
        guard Self.names(in: mod).contains(where: { $0.lowercased() == Self.list }) || Self.hasPictures(mod) else { return ModContents(parts: []) }
        return ModContents(parts: [ModContents.Part(kind: .resourceMod, locations: [mod], replaces: [Self.list])])
    }

    private func collect(_ folder: URL, path: [String], into found: inout [FoundMod]) {
        let title = path.lazy.reversed().compactMap(Self.title).first
        if Self.names(in: folder).contains(where: { $0.lowercased() == Self.list }) || Self.title(path[path.count - 1]) != nil && Self.hasPictures(folder) {
            let name = path.last { Self.title($0) == nil && !Self.memoryStick.contains($0.lowercased()) }
            found.append(FoundMod(name: name ?? path[path.count - 1], folder: folder, title: title))
            return
        }
        for child in Self.folders(in: folder) { collect(child, path: path + [child.lastPathComponent], into: &found) }
    }

    /// Discs are written with and without a hyphen.
    private static func title(_ name: String) -> TitleID? {
        let code = name.replacingOccurrences(of: "-", with: "").uppercased()
        return PSPCode.isDisc(code) ? GamePlatform.psp.title(code) : nil
    }

    private static func names(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    private static func folders(in folder: URL) -> [URL] {
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.sorted { $0.path < $1.path }
    }

    private static func hasPictures(_ folder: URL) -> Bool {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return files?.contains { ($0 as? URL).map { pictures.contains($0.pathExtension.lowercased()) } ?? false } ?? false
    }
}
