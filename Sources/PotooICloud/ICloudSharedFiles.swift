#if canImport(Darwin)
import Foundation
import PotooInterface

public actor ICloudSharedFiles: SharedFiles {
    static let folderName = "Console"
    static let readingPatience: Duration = .seconds(5)
    private static let log = Log("shared-files")

    private let container: String?
    private let local: URL

    public init(container: String?, local: URL) {
        self.container = container
        self.local = local
    }

    public func folder(_ name: String) async throws(Reason) -> URL {
        let (folder, isShared) = try await place(name)
        if isShared, await !CloudFiles.bringHere((try? FolderListing.files(under: folder)) ?? [], patience: Self.readingPatience) {
            Self.log.problem("folder=\(name) phase=read-without-every-file")
        }
        return folder
    }

    public func folderToChange(_ name: String) async throws(Reason) -> URL {
        let (folder, isShared) = try await place(name)
        if isShared { try await CloudFiles.bringDown(FolderListing.files(under: folder)) }
        return folder
    }

    private func place(_ name: String) async throws(Reason) -> (folder: URL, isShared: Bool) {
        let here = local.appendingPathComponent(name, isDirectory: true)
        guard let documents = await CloudFiles.documents(in: container) else {
            do {
                try FileManager.default.createDirectory(at: here, withIntermediateDirectories: true)
            } catch {
                throw Reason(error)
            }
            return (here, false)
        }
        let folder = documents.appendingPathComponent(Self.folderName, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try CloudFiles.coordinated(writing: folder) { url in
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
        SharedFolder.moveIn(here, to: folder) { file, target in
            try FileManager.default.setUbiquitous(true, itemAt: file, destinationURL: target)
        }
        return (folder, true)
    }
}
#endif
