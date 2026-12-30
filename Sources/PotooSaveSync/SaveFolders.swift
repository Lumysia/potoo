import Foundation
import PotooInterface

/// Where saves are in a channel's folder, the same on every device and in every channel.
struct SaveFolders {
    let shared: URL

    var saves: URL { shared.appendingPathComponent("Saves", isDirectory: true) }

    func players(of title: TitleID) -> URL {
        saves.appendingPathComponent(title.rawValue, isDirectory: true)
    }

    /// The device's save has a folder of its owner's, since the engine gives it the same name whoever it belongs to.
    func device(of owner: PersonRef, _ title: TitleID) -> URL {
        players(of: title).appendingPathComponent(LineageFile.space(of: owner), isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }

    /// From before saves were separate.
    func joint(of person: PersonRef, _ title: TitleID) -> URL {
        shared.appendingPathComponent(LineageFile.space(of: person), isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }

    static func history(in folder: URL) -> URL {
        folder.appendingPathComponent(LineageFile.folderName, isDirectory: true)
    }

    func titles(of files: [URL]) -> Set<TitleID> {
        let root = saves.standardizedFileURL.pathComponents
        let folders = files.compactMap { file -> String? in
            let parts = file.standardizedFileURL.pathComponents
            return parts.count > root.count && parts.starts(with: root) ? parts[root.count] : nil
        }
        return Set(folders.filter { $0.utf8.count <= GamePlatform.longestTitle && TitleTag.accepts($0) }.map { TitleID($0) })
    }
}
