import Foundation
import PotooInterface

public struct PackageFile: Hashable, Sendable {
    public var url: URL
    public var size: Int64
    public var modified: Double
}

public enum GameFolders {
    public static func packages(in folder: URL, formats: Set<PackageFormat>, excluding: [URL] = []) -> [PackageFile]? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil,
              let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        let excluded = Set(excluding.map { GameFolderList.normalized($0.path) })
        var found: [PackageFile] = []
        for case let url as URL in walk {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true {
                if excluded.contains(GameFolderList.normalized(url.path)) { walk.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, let format = PackageFormat(fileName: url.lastPathComponent), formats.contains(format),
                  let size = values.fileSize, let modified = values.contentModificationDate else { continue }
            found.append(PackageFile(url: url, size: Int64(size), modified: modified.timeIntervalSince1970))
        }
        return found.sorted { $0.url.path < $1.url.path }
    }
}
