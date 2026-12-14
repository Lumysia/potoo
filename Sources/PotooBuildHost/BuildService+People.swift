import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// Records the chunks a device keeps, replacing what it reported before, so cleanup leaves them.
    public func hold(_ held: HeldChunks, from person: PersonID) throws(Reason) {
        try database.writing { db in
            try HeldRow.filter(Column("device") == held.device.rawValue).deleteAll(db)
            for digest in Set(held.chunks) {
                try HeldRow(device: held.device.rawValue, digest: digest.rawValue).insert(db)
            }
        }
    }

    /// The stored file behind a chunk the transport offered, by the id devices fetch it with.
    public func storedFile(of chunk: Digest) throws(Reason) -> URL? {
        guard let row = try database.reading({ db in try ChunkRow.fetchOne(db, key: chunk.rawValue) }) else { return nil }
        let stored = Digest(row.stored)
        guard layout.chunks.contains(stored) else { return nil }
        return try layout.chunks.url(of: stored)
    }

    /// Tells everyone who may use the host how it stands now, also while nothing runs.
    public func announce() async {
        await publishStatus(force: true)
    }
}
