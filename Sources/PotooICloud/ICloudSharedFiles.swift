#if canImport(Darwin)
import Foundation
import PotooInterface

/// Shared files in the app's iCloud container, beside the saves: `Documents/Console/<name>`,
/// the same for every person on the Apple account, as a console's amiibo and cheats are the
/// console's. Without iCloud the same folders are kept on this device, and they move into the
/// container the first time it is there.
public actor ICloudSharedFiles: SharedFiles {
    static let folderName = "Console"

    private let container: String?
    private let local: URL

    /// `container` is the iCloud container identifier; nil takes the app's first one. `local` is
    /// where the folders are while the account has no iCloud.
    public init(container: String?, local: URL) {
        self.container = container
        self.local = local
    }

    public func folder(_ name: String) async throws(Reason) -> URL {
        let here = local.appendingPathComponent(name, isDirectory: true)
        guard let documents = await CloudFiles.documents(in: container) else {
            do {
                try FileManager.default.createDirectory(at: here, withIntermediateDirectories: true)
            } catch {
                throw Reason(error)
            }
            return here
        }
        let folder = documents.appendingPathComponent(Self.folderName, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        try CloudFiles.coordinated(writing: folder) { url in
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        Self.moveIn(here, to: folder) { file, target in
            try FileManager.default.setUbiquitous(true, itemAt: file, destinationURL: target)
        }
        try await CloudFiles.bringDown(CloudFiles.files(under: folder))
        return folder
    }

    /// Moves what only this device had into the shared folder and drops the rest: where both
    /// have a file, the shared one is what every other device already uses.
    static func moveIn(_ local: URL, to shared: URL, move: (URL, URL) throws -> Void) {
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: local, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        let root = local.standardizedFileURL.pathComponents.count
        for case let file as URL in walker where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let target = file.standardizedFileURL.pathComponents.dropFirst(root).reduce(shared) { $0.appendingPathComponent($1) }
            guard !manager.fileExists(atPath: target.path) else { continue }
            try? manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? move(file, target)
        }
        try? manager.removeItem(at: local)
    }
}
#endif
