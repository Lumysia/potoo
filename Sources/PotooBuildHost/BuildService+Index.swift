import Foundation
import GRDB
import PotooInterface

extension BuildService {
    public func storeIndex() throws(Reason) -> HostStoreIndex {
        let rows = try database.reading { db in try ChunkRow.fetchAll(db) }
        var files: [String: String] = [:]
        for row in rows {
            let stored = Digest(row.stored)
            guard layout.chunks.contains(stored), let url = try? layout.chunks.url(of: stored) else { continue }
            files[row.fileID] = url.path
        }
        return HostStoreIndex(files: files)
    }
}
