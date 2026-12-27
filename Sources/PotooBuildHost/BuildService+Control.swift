import Foundation
import GRDB
import PotooInterface

extension BuildService {
    public func describeControl() async throws(Reason) {
        let readable = try readableSources()
        for engine in engines where engine.reading != nil {
            let waiting = try database.reading { db in
                try SourceRow.fetchAll(db, sql: """
                    SELECT source.* FROM source LEFT JOIN sourceEngine ON source = digest AND engine = ?
                    WHERE reads IS NULL OR (reads AND digest NOT IN (SELECT source FROM control))
                    """, arguments: [engine.id.rawValue])
            }.compactMap { readable.contains($0.digest) ? $0.package : nil }.filter { engine.setup.builder.packageFormats.contains($0.format) }
            guard !waiting.isEmpty else { continue }
            let found = try await describe(waiting, with: engine)
            try database.writing { db in
                for (source, description) in zip(waiting, found) {
                    guard let description else { continue }
                    try SourceRow.filter(key: source.digest.rawValue).filter(Column("title") == nil).updateAll(db, Column("title").set(to: description.title.rawValue), Column("kind").set(to: description.kind), Column("version").set(to: description.version), Column("isLayered").set(to: description.isLayered))
                }
            }
        }
        try await findBanners()
        let offered = try offeredImages()
        let stored = try storedCovers().values.flatMap(\.values).map(\.digest) + storedBanners().values
        for image in Set(stored) where offered[image] == nil {
            try await offer(stored: image)
        }
    }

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
            guard let found = await banner(of: title, to: file) else { break }
            var row = BannerRow(title: title, stored: nil)
            if found {
                let stored = try layout.chunks.adopt(file)
                try await offer(stored: stored)
                row.stored = stored.rawValue
            }
            try database.writing { db in try row.save(db) }
        }
    }

    private func banner(of title: String, to file: URL) async -> Bool? {
        var isKnown = true
        for engine in engines {
            guard let found = try? await engine.setup.builder.banner(of: TitleID(title), to: file) else {
                isKnown = false
                continue
            }
            if found { return true }
        }
        return isKnown ? false : nil
    }

    func describe(_ source: Digest, named name: String) async throws(Reason) -> SourceDescription? {
        guard let format = PackageFormat(fileName: name) else { return nil }
        var description: SourceDescription?
        var failure: Reason? = .engineNotSetUp
        var isRead = false
        for engine in engines where engine.reading != nil && engine.setup.builder.packageFormats.contains(format) {
            do throws(Reason) {
                let found = try await describe([(source, format)], with: engine).first ?? nil
                description = description ?? found
                isRead = true
            } catch {
                failure = error
            }
        }
        if let failure, !isRead { throw failure }
        return description
    }

    private func describe(_ sources: [(digest: Digest, format: PackageFormat)], with engine: HostedEngine) async throws(Reason) -> [SourceDescription?] {
        guard let commit = engine.reading else { return [] }
        let control = layout.staged.appending(path: "control-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: control) }
        let found = try await engine.setup.builder.describe(try sources.map { source throws(Reason) in PackageSource(url: try location(of: source.digest), format: source.format) }, at: commit, control: control)
        let known = try database.reading { db in
            try Set(ControlRow.fetchAll(db).map(\.source))
        }
        for (source, description) in zip(sources.map(\.digest), found) {
            try database.writing { db in try SourceEngineRow(source: source.rawValue, engine: engine.id.rawValue, reads: description != nil).save(db) }
            guard !known.contains(source.rawValue), let images = description?.covers else { continue }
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

    func covers() throws(Reason) -> [String: [String: CoverImage]] {
        let offered = try offeredImages()
        return try storedCovers().mapValues { covers in
            covers.compactMapValues { cover in offered[cover.digest].map { CoverImage(digest: $0, size: cover.size) } }
        }
    }

    func banners() throws(Reason) -> [String: CoverImage] {
        let offered = try offeredImages()
        var banners: [String: CoverImage] = [:]
        for (title, stored) in try storedBanners() {
            guard let fileID = offered[stored] else { continue }
            banners[title] = CoverImage(digest: fileID, size: try layout.chunks.size(of: stored))
        }
        return banners
    }

    func displayVersions() throws(Reason) -> [String: String] {
        let rows = try database.reading { db in try ControlRow.filter(Column("displayVersion") != nil).fetchAll(db) }
        return Dictionary(rows.compactMap { row in row.displayVersion.map { (row.source, $0) } }, uniquingKeysWith: { first, _ in first })
    }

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
