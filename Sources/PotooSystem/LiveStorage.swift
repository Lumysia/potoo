import Foundation
import PotooInterface

public struct LiveStorage: AppStorage {
    public let root: URL

    public init(root: URL) throws(Reason) {
        self.root = root
        do {
            for folder in AppFolder.allCases {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(folder.rawValue, isDirectory: true), withIntermediateDirectories: true)
            }
        } catch {
            throw Reason(error)
        }
    }

    public func folder(_ folder: AppFolder) -> URL {
        root.appendingPathComponent(folder.rawValue, isDirectory: true)
    }

    public func availableBytes() async throws(Reason) -> Int64 {
        do {
            #if canImport(Darwin)
            let values = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let bytes = values.volumeAvailableCapacityForImportantUsage { return bytes }
            #endif
            let attributes = try FileManager.default.attributesOfFileSystem(forPath: root.path)
            return (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        } catch {
            throw Reason(error)
        }
    }
}
