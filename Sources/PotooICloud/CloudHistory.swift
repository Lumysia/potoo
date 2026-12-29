import Foundation
import PotooInterface

/// The one writer of a device's file in a game's save history, for the app and for the program that looks after a game while the app is closed.
public struct CloudHistory: SaveHistoryWriter {
    public init() {}

    public func append(_ entry: SaveLineageEntry, owner: SaveOwner, by device: DeviceRef, in folder: URL) async throws(Reason) {
        try await writing(Self.file(of: device, in: folder)) { file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LineageFile.append(entry, owner: owner, to: file)
        }
    }

    public func mend(in folder: URL, by device: DeviceRef) async throws(Reason) {
        try await writing(Self.file(of: device, in: folder)) { file in try LineageFile.mend(file) }
    }

    private static func file(of device: DeviceRef, in folder: URL) -> URL {
        folder.appendingPathComponent(LineageFile.folderName, isDirectory: true).appendingPathComponent(LineageFile.name(for: device))
    }

    private func writing(_ file: URL, _ write: (URL) throws -> Void) async throws(Reason) {
        #if canImport(Darwin)
        if FileManager.default.fileExists(atPath: file.path) { try await CloudFiles.bringDown([file]) }
        try CloudFiles.coordinated(writing: file, options: .forMerging, write)
        #else
        do {
            try write(file)
        } catch {
            throw Reason(error)
        }
        #endif
    }
}
