import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// Reads the art of every game source imported before the host kept art, once, and offers
    /// every stored image through this host's transport.
    public func describeArt() async throws(Reason) {
        let missing = try database.reading { db in
            try String.fetchAll(db, sql: "SELECT digest FROM source WHERE title IS NOT NULL AND digest NOT IN (SELECT source FROM art)")
        }
        if !missing.isEmpty { _ = try await describe(missing.map { Digest($0) }) }
        let offered = try offeredImages()
        for image in Set(try storedCovers().values.flatMap(\.values).map(\.digest)) where offered[image] == nil {
            try await offer(stored: image)
        }
    }

    /// What each source is, keeping its art: every image is stored like a chunk and offered.
    func describe(_ sources: [Digest]) async throws(Reason) -> [SourceDescription?] {
        let art = layout.staged.appending(path: "art-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: art) }
        let found = try await engine.describe(try sources.map { source throws(Reason) in try layout.sources.url(of: source) }, art: art)
        for (source, description) in zip(sources, found) {
            guard let images = description?.covers else { continue }
            var covers: [String: CoverImage] = [:]
            for (tag, file) in images {
                let stored = try layout.chunks.add(file)
                try await offer(stored: stored)
                covers[tag] = CoverImage(digest: stored, size: try layout.chunks.size(of: stored))
            }
            let row = ArtRow(source: source.rawValue, covers: try Wire.encode(covers))
            try database.writing { db in try row.save(db) }
        }
        return found
    }

    /// Each source's covers under the ids this host's transport fetches them by.
    func covers() throws(Reason) -> [String: [String: CoverImage]] {
        let offered = try offeredImages()
        return try storedCovers().mapValues { covers in
            covers.compactMapValues { cover in offered[cover.digest].map { CoverImage(digest: $0, size: cover.size) } }
        }
    }

    private func storedCovers() throws(Reason) -> [String: [String: CoverImage]] {
        let rows = try database.reading { db in try ArtRow.fetchAll(db) }
        return Dictionary(rows.compactMap { row in (try? Wire.decode([String: CoverImage].self, from: row.covers)).map { (row.source, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    private func offeredImages() throws(Reason) -> [Digest: Digest] {
        let rows = try database.reading { db in try ChunkRow.fetchAll(db) }
        return Dictionary(rows.filter { transport.recognizes(Digest($0.fileID)) }.map { (Digest($0.stored), Digest($0.fileID)) }, uniquingKeysWith: { first, _ in first })
    }

    private func offer(stored: Digest) async throws(Reason) {
        let fileID = try await transport.offer(try layout.chunks.url(of: stored), sha256: stored)
        try database.writing { db in try ChunkRow(fileID: fileID.rawValue, stored: stored.rawValue).save(db) }
    }
}
