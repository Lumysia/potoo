import Foundation
import PotooInterface

/// Copies a folder to another drive as it is. A file with several names (hard links) is copied
/// once and its other names are linked to the copy, so a folder whose files share their bytes
/// takes no more room after the copy than before; symbolic links are made again as they were;
/// other files are copied with their permissions.
enum FolderCopy {
    /// The bytes the folder's files take, each file counted once however many names it has.
    static func size(of folder: URL) throws(Reason) -> Int64 {
        var seen: Set<FileIdentity> = []
        var bytes: Int64 = 0
        try walk(folder) { _, attributes throws(Reason) in
            guard attributes.type == .typeRegular, seen.insert(FileIdentity(attributes)).inserted else { return }
            bytes += attributes.size
        }
        return bytes
    }

    /// Copies `source` to `destination`, which must not exist, reporting the bytes copied so far.
    /// Stops with `cancelled` when its task is cancelled; what was copied stays for the caller to remove.
    static func copy(_ source: URL, to destination: URL, progress: (Int64) -> Void) throws(Reason) {
        let manager = FileManager.default
        var copies: [FileIdentity: URL] = [:]
        var copied: Int64 = 0
        let base = source.standardizedFileURL.pathComponents.count
        try walk(source) { url, attributes throws(Reason) in
            if Task.isCancelled { throw .cancelled }
            let target = url.standardizedFileURL.pathComponents.dropFirst(base).reduce(destination) { $0.appendingPathComponent($1) }
            do {
                switch attributes.type {
                case .typeDirectory:
                    try manager.createDirectory(at: target, withIntermediateDirectories: false)
                case .typeSymbolicLink:
                    try manager.createSymbolicLink(atPath: target.path, withDestinationPath: manager.destinationOfSymbolicLink(atPath: url.path))
                case .typeRegular:
                    let identity = FileIdentity(attributes)
                    if let first = copies[identity] {
                        try manager.linkItem(at: first, to: target)
                        return
                    }
                    try manager.copyItem(at: url, to: target)
                    if attributes.names > 1 { copies[identity] = target }
                    copied += attributes.size
                    progress(copied)
                default:
                    return
                }
            } catch {
                throw Reason(error)
            }
        }
    }

    /// Visits a folder and everything in it, each folder before what it holds, without following
    /// symbolic links.
    private static func walk(_ url: URL, _ visit: (URL, Attributes) throws(Reason) -> Void) throws(Reason) {
        let attributes = try Attributes(of: url)
        try visit(url, attributes)
        guard attributes.type == .typeDirectory else { return }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
        } catch {
            throw Reason(error)
        }
        for name in names {
            try walk(url.appendingPathComponent(name), visit)
        }
    }

    private struct Attributes {
        let type: FileAttributeType?
        let size: Int64
        let names: Int
        let volume: Int
        let file: Int

        init(of url: URL) throws(Reason) {
            let values: [FileAttributeKey: Any]
            do {
                values = try FileManager.default.attributesOfItem(atPath: url.path)
            } catch {
                throw Reason(error)
            }
            type = values[.type] as? FileAttributeType
            size = (values[.size] as? NSNumber)?.int64Value ?? 0
            names = (values[.referenceCount] as? NSNumber)?.intValue ?? 1
            volume = (values[.systemNumber] as? NSNumber)?.intValue ?? 0
            file = (values[.systemFileNumber] as? NSNumber)?.intValue ?? 0
        }
    }

    private struct FileIdentity: Hashable {
        let volume: Int
        let file: Int

        init(_ attributes: Attributes) {
            volume = attributes.volume
            file = attributes.file
        }
    }
}
