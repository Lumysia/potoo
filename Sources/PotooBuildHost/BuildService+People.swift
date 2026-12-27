import Foundation
import GRDB
import PotooInterface

extension BuildService {
    public func hold(_ held: HeldChunks, from person: PersonRef) throws(Reason) {
        try database.writing { db in
            try HeldRow.filter(Column("device") == held.device.rawValue).deleteAll(db)
            for digest in Set(held.chunks) {
                try HeldRow(device: held.device.rawValue, digest: digest.rawValue).insert(db)
            }
        }
        askToTidy()
    }

    public func storedFile(of chunk: Digest) throws(Reason) -> URL? {
        guard let row = try database.reading({ db in try ChunkRow.fetchOne(db, key: chunk.rawValue) }) else { return nil }
        let stored = Digest(row.stored)
        guard layout.chunks.contains(stored) else { return nil }
        return try layout.chunks.url(of: stored)
    }

    public func announce() async {
        await publishStatus(force: true)
    }
}
