import Foundation
import PotooInterface

/// The app's folders under one root, except installed games, which may be kept on another drive
/// (`GamesFolderRecord`). The games folder isn't made here: the installer makes it once its drive
/// is there, so nothing is ever created where a drive isn't connected.
public struct LiveStorage: AppStorage {
    public let root: URL
    let games: GamesFolderRecord

    public init(root: URL, volumes: URL = FolderPresence.volumes) throws(Reason) {
        self.root = root
        games = try GamesFolderRecord(
            file: root.appendingPathComponent(GamesFolderRecord.fileName),
            defaultFolder: root.appendingPathComponent(AppFolder.installs.rawValue, isDirectory: true),
            volumes: volumes
        )
        do {
            for folder in AppFolder.allCases where folder != .installs {
                try FileManager.default.createDirectory(at: self.folder(folder), withIntermediateDirectories: true)
            }
        } catch {
            throw Reason(error)
        }
        do throws(Reason) {
            try games.finish()
        } catch {
            Log("storage").problem("phase=leave-folder reason=\(error.logged)")
        }
    }

    public func folder(_ folder: AppFolder) -> URL {
        folder == .installs ? games.folder : root.appendingPathComponent(folder.rawValue, isDirectory: true)
    }

    public func availableBytes(in folder: AppFolder) async throws(Reason) -> Int64 {
        let url = self.folder(folder)
        if FolderPresence.of(url, volumes: games.volumes) == .disconnected {
            throw Reason.gamesLocationDisconnected.with(["volume": FolderPresence.volumeName(of: url, volumes: games.volumes)])
        }
        return try Volume.freeBytes(at: url)
    }
}
