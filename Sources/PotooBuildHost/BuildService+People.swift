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
        if let row = try database.reading({ db in try ChunkRow.fetchOne(db, key: chunk.rawValue) }) {
            return try layout.chunks.existing(Digest(row.stored))
        }
        guard let row = try library.reading({ db in try ImageRow.fetchOne(db, key: chunk.rawValue) }) else { return nil }
        return try layout.images.existing(Digest(row.stored))
    }

    public func announce() async {
        await publishStatus(force: true)
    }
}
