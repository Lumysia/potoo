import Foundation
import PotooInterface

/// The one writer of a device's file in a game's save history, for the app and for the program that looks after a game while the app is closed.
public struct HistoryWriter: SaveHistoryWriter {
    private let files: any ChannelFiles

    public init(_ files: any ChannelFiles) {
        self.files = files
    }

    public func append(_ entry: SaveLineageEntry, owner: SaveOwner, by device: DeviceRef, in folder: URL) async throws(Reason) {
        let history = SaveFolders.history(in: folder)
        try await change(device, in: history) { file in
            try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
            try LineageFile.append(entry, owner: owner, to: file)
        }
    }

    public func mend(in folder: URL, by device: DeviceRef) async throws(Reason) {
        try await change(device, in: SaveFolders.history(in: folder), LineageFile.mend)
    }

    private func change(_ device: DeviceRef, in history: URL, _ body: (URL) throws -> Void) async throws(Reason) {
        let file = history.appendingPathComponent(LineageFile.name(for: device))
        if FileManager.default.fileExists(atPath: file.path) { try await files.bringDown([file]) }
        try files.change(file, body)
    }
}
