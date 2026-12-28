import Foundation
import PotooInterface

/// The one writer of a device's file in a game's save history, for the app and for the program that looks after a game while the app is closed.
public struct CloudHistory: SaveHistoryWriter {
    public init() {}

    public func append(_ entry: SaveLineageEntry, owner: SaveOwner, in folder: URL) async throws(Reason) {
        let lineage = folder.appendingPathComponent(LineageFile.folderName, isDirectory: true)
        let file = lineage.appendingPathComponent(LineageFile.name(for: entry.device))
        #if canImport(Darwin)
        if FileManager.default.fileExists(atPath: file.path) { try await CloudFiles.bringDown([file]) }
        try CloudFiles.coordinated(writing: file, options: .forMerging) { url in try write(entry, owner, to: url, in: lineage) }
        #else
        do {
            try write(entry, owner, to: file, in: lineage)
        } catch {
            throw Reason(error)
        }
        #endif
    }

    private func write(_ entry: SaveLineageEntry, _ owner: SaveOwner, to file: URL, in lineage: URL) throws {
        try FileManager.default.createDirectory(at: lineage, withIntermediateDirectories: true)
        try LineageFile.append(entry, owner: owner, to: file)
    }
}
