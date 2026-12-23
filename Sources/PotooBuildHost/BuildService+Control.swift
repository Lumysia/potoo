import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// Has the engine at hand and everything the host knows of its games read with it.
    public func getReady() async throws(Reason) {
        try await engine.prepare()
        try await describeControl()
    }

    /// Reads the control data of every game source imported before the host kept it, once, and
    /// offers every stored image through this host's transport.
    public func describeControl() async throws(Reason) {
        let missing = try database.reading { db in
            try String.fetchAll(db, sql: "SELECT digest FROM source WHERE title IS NOT NULL AND digest NOT IN (SELECT source FROM control)")
        }
        let readable = try readableSources()
        let waiting = missing.filter { readable.contains($0) }
        if !waiting.isEmpty { _ = try await describe(waiting.map { Digest($0) }) }
        try await findBanners()
        let offered = try offeredImages()
        let stored = try storedCovers().values.flatMap(\.values).map(\.digest) + storedBanners().values
        for image in Set(stored) where offered[image] == nil {
            try await offer(stored: image)
        }
    }

    /// Asks the engine for the wide art of every game that has no answer yet, storing and
    /// offering what it finds. An unknown answer (no network) ends the round; the rest are asked
    /// again next time.
    public func findBanners() async throws(Reason) {
        let titles = try database.reading { db in
            try String.fetchAll(db, sql: "SELECT DISTINCT title FROM source WHERE kind = 'base' AND title NOT IN (SELECT title FROM banner) ORDER BY title")
        }
        guard !titles.isEmpty else { return }
        let folder = layout.staged.appending(path: "banners-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        for title in titles {
            let file = folder.appending(path: title)
            guard let found = try? await engine.banner(of: TitleID(title), to: file) else { break }
            var row = BannerRow(title: title, stored: nil)
            if found {
                let stored = try layout.chunks.adopt(file)
                try await offer(stored: stored)
                row.stored = stored.rawValue
            }
            try database.writing { db in try row.save(db) }
        }
    }

    /// What each source is, keeping its control data: every image is stored like a chunk and offered.
    func describe(_ sources: [Digest]) async throws(Reason) -> [SourceDescription?] {
        let control = layout.staged.appending(path: "control-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: control) }
        let found = try await engine.describe(try sources.map { source throws(Reason) in try location(of: source) }, control: control)
        for (source, description) in zip(sources, found) {
            guard let images = description?.covers else { continue }
            var covers: [String: CoverImage] = [:]
            for (tag, file) in images {
                let stored = try layout.chunks.adopt(file)
                try await offer(stored: stored)
                covers[tag] = CoverImage(digest: stored, size: try layout.chunks.size(of: stored))
            }
            let row = ControlRow(source: source.rawValue, covers: try Wire.encode(covers), displayVersion: description?.displayVersion, names: try Wire.encode(description?.names ?? [:]))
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

    /// Each game's wide art under the id this host's transport fetches it by.
    func banners() throws(Reason) -> [String: CoverImage] {
        let offered = try offeredImages()
        var banners: [String: CoverImage] = [:]
        for (title, stored) in try storedBanners() {
            guard let fileID = offered[stored] else { continue }
            banners[title] = CoverImage(digest: fileID, size: try layout.chunks.size(of: stored))
        }
        return banners
    }

    /// Each source's display version, for the sources whose control data says one.
    func displayVersions() throws(Reason) -> [String: String] {
        let rows = try database.reading { db in try ControlRow.filter(Column("displayVersion") != nil).fetchAll(db) }
        return Dictionary(rows.compactMap { row in row.displayVersion.map { (row.source, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    /// Each source's names, for the sources whose control data carries any.
    static func storedNames(_ db: Database) throws -> [String: LocalizedText] {
        Dictionary(try ControlRow.fetchAll(db).compactMap { row in
            let names = try Wire.decode([String: String].self, from: row.names)
            return names.isEmpty ? nil : (row.source, LocalizedText(names))
        }, uniquingKeysWith: { first, _ in first })
    }

    private func storedCovers() throws(Reason) -> [String: [String: CoverImage]] {
        let rows = try database.reading { db in try ControlRow.fetchAll(db) }
        return Dictionary(rows.compactMap { row in (try? Wire.decode([String: CoverImage].self, from: row.covers)).map { (row.source, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    private func storedBanners() throws(Reason) -> [String: Digest] {
        let rows = try database.reading { db in try BannerRow.filter(Column("stored") != nil).fetchAll(db) }
        return Dictionary(rows.compactMap { row in row.stored.map { (row.title, Digest($0)) } }, uniquingKeysWith: { first, _ in first })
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
