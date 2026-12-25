import Foundation
import PotooBuildHost
import PotooInterface

/// A folder an engine made, as the parts a device keeps: its big files each one stored once, and
/// everything else of it in one archive.
public enum FolderParts {
    public static let bigFile: Int64 = 32 << 20

    /// The big files leave `folder` for `space`, where the archive goes too.
    public static func split(_ folder: URL, as path: String, role: ChunkRole, bigFiles: ChunkRole, into space: URL) throws(Reason) -> [EnginePart] {
        let manager = FileManager.default
        let kept = space.appending(path: "big", directoryHint: .isDirectory)
        var parts: [EnginePart] = []
        do {
            try manager.createDirectory(at: kept, withIntermediateDirectories: true)
            for (index, file) in try self.bigFiles(in: folder).enumerated() {
                let moved = kept.appending(path: "\(index)")
                try manager.moveItem(at: folder.appending(path: file), to: moved)
                parts.append(EnginePart(role: bigFiles, file: moved, path: "\(path)/\(file)"))
            }
        } catch {
            throw Reason(error)
        }
        let archive = space.appending(path: "folder.tar")
        try FolderArchive.write(folder, to: archive)
        return [EnginePart(role: role, file: archive, path: path, isArchive: true)] + parts
    }

    private static func bigFiles(in folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted().filter { path in
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.appending(path: path).path)
            return attributes[.type] as? FileAttributeType == .typeRegular && ((attributes[.size] as? NSNumber)?.int64Value ?? 0) >= bigFile
        }
    }
}
