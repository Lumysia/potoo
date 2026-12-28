import Foundation
import PotooInterface

struct ModIdentity: Codable, Equatable {
    var id: WorkshopEntryID
    var added: Date
    var author: PersonRef?
    var listing: String?
    var files: [[Digest]] = []

    static let fileName = ".potoo-mod.json"

    static func read(in mod: URL) -> ModIdentity? {
        guard let data = try? Data(contentsOf: mod.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(ModIdentity.self, from: data)
    }

    func write(in mod: URL) throws(Reason) {
        do {
            try JSONEncoder().encode(self).write(to: mod.appendingPathComponent(Self.fileName), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }
}

struct StoredMod {
    var title: TitleID
    var folder: URL
    var identity: ModIdentity
    var contents: ModContents

    var name: String { folder.lastPathComponent }
    var replaces: Set<String> { contents.parts.reduce(into: []) { $0.formUnion($1.replaces) } }

    var entry: WorkshopEntry {
        WorkshopEntry(
            id: identity.id,
            parts: zip(contents.parts, identity.files).map { WorkshopPart(kind: $0.kind, files: $1) },
            author: identity.author,
            name: LocalizedText(["en": name]),
            games: [title],
            builds: contents.builds,
            published: identity.added
        )
    }

    static func read(_ folder: URL, of title: TitleID, layout: any ModLayout, replacing earlier: ModIdentity? = nil) throws(Reason) -> StoredMod {
        let contents = layout.contents(of: folder)
        var identity = ModIdentity.read(in: folder) ?? earlier ?? ModIdentity(id: .random(), added: Date())
        let listing = Self.listing(of: contents)
        if identity.listing != listing || identity.files.count != contents.parts.count {
            identity.files = try contents.parts.map { part throws(Reason) in try digests(of: part) }
            identity.listing = listing
            try identity.write(in: folder)
        }
        return StoredMod(title: title, folder: folder, identity: identity, contents: contents)
    }

    private struct PartFiles {
        var files: [(name: String, url: URL)] = []
        var isTree = false
    }

    private static func files(of part: ModContents.Part) -> PartFiles {
        var found = PartFiles()
        for location in part.locations {
            guard (try? location.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                found.files.append((location.lastPathComponent, location))
                continue
            }
            found.isTree = true
            found.files += tree(location, prefix: "")
        }
        return found
    }

    private static func tree(_ folder: URL, prefix: String) -> [(name: String, url: URL)] {
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return children.sorted { $0.lastPathComponent < $1.lastPathComponent }.flatMap { child -> [(name: String, url: URL)] in
            let name = prefix + child.lastPathComponent
            return (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? tree(child, prefix: name + "/") : [(name, child)]
        }
    }

    private static func listing(of contents: ModContents) -> String {
        var lines = ""
        for part in contents.parts {
            lines += "\(part.kind.rawValue)\n"
            for file in files(of: part).files {
                let values = try? file.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                lines += "\(file.name)\t\(values?.fileSize ?? -1)\t\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)\n"
            }
        }
        return Digest.sha256(of: Data(lines.utf8)).rawValue
    }

    private static func digests(of part: ModContents.Part) throws(Reason) -> [Digest] {
        let found = files(of: part)
        guard found.isTree else {
            return try found.files.map { file throws(Reason) in try Digest.sha256(ofFile: file.url) }
        }
        var lines = ""
        for file in found.files {
            if Task.isCancelled { throw Reason.cancelled }
            lines += "\(file.name)\t\(try Digest.sha256(ofFile: file.url).rawValue)\n"
        }
        return [.sha256(of: Data(lines.utf8))]
    }
}
