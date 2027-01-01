import Foundation
import GRDB
import PotooInterface

extension BuildService {
    public func describeControl() async throws(Reason) {
        let readable = try readableSources()
        for engine in engines where engine.reading != nil {
            let rows = try database.reading { db in
                try SourceRow.fetchAll(db, sql: """
                    SELECT source.* FROM source LEFT JOIN sourceEngine ON source = digest AND engine = ?
                    WHERE reads IS NULL OR (reads AND digest NOT IN (SELECT source FROM control))
                    """, arguments: [engine.id.rawValue])
            }
            let waiting = rows.compactMap { row in readable.contains(row.digest) ? engine.setup.builder.format(of: row).map { (digest: Digest(row.digest), format: $0) } : nil }
            guard !waiting.isEmpty else { continue }
            let known = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.title.map { (row.digest, TitleID($0)) } })
            let found = try await describe(waiting, with: engine, ofGames: known)
            try database.writing { db in
                for (source, description) in zip(waiting, found) {
                    guard let description else { continue }
                    try SourceRow.filter(key: source.digest.rawValue).filter(Column("title") == nil).updateAll(db, Column("title").set(to: description.title.rawValue), Column("kind").set(to: description.kind), Column("version").set(to: description.version), Column("isLayered").set(to: description.isLayered))
                }
            }
        }
        wantShopArt.yield()
        let offered = try offeredImages()
        let stored = try storedCovers().values.flatMap(\.values).map(\.digest) + storedShopArt().compactMap(\.stored).map { Digest($0) }
        for image in Set(stored) where offered[image] == nil {
            try await offer(stored: image)
        }
    }

    /// Every game's banner, and the cover of a game whose own files carry none. False when a shop
    /// couldn't be reached and some is still to be asked for.
    @discardableResult
    public func findShopArt() async throws(Reason) -> Bool {
        let wanted = try wantedShopArt()
        guard !wanted.isEmpty else { return true }
        let folder = layout.staged.appending(path: "shop-art-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        for (title, kind) in wanted {
            let file = folder.appending(path: "\(title)-\(kind.rawValue)")
            guard let found = await art(kind, of: title, to: file) else { return false }
            var row = ShopArtRow(title: title, kind: kind, stored: nil)
            if found {
                let stored = try layout.chunks.adopt(file)
                try await offer(stored: stored)
                row.stored = stored.rawValue
            }
            try database.writing { db in try row.save(db) }
        }
        return true
    }

    private func wantedShopArt() throws(Reason) -> [(title: String, kind: ArtKind)] {
        let covered = Set(try storedCovers().filter { !$0.value.isEmpty }.keys)
        let (sources, asked) = try database.reading { db in
            (try SourceRow.filter(Column("title") != nil).order(Column("title")).fetchAll(db), try ShopArtRow.fetchAll(db))
        }
        let games = Dictionary(grouping: sources) { $0.title ?? "" }.filter { $0.value.contains { $0.kind == .base } }.sorted { $0.key < $1.key }
        let bare = games.filter { game in !game.value.contains { $0.kind != .dlc && covered.contains($0.digest) } }
        return (bare.map { ($0.key, .cover) } + games.map { ($0.key, .banner) }).filter { title, kind in
            !asked.contains { $0.title == title && $0.kind == kind }
        }
    }

    private func art(_ kind: ArtKind, of title: String, to file: URL) async -> Bool? {
        var isKnown = true
        for engine in engines {
            guard let found = try? await engine.setup.builder.art(kind, of: TitleID(title), to: file) else {
                isKnown = false
                continue
            }
            if found { return true }
        }
        return isKnown ? false : nil
    }

    func describe(_ source: Digest, named name: String) async throws(Reason) -> SourceDescription? {
        var description: SourceDescription?
        var failure: Reason?
        for engine in engines {
            guard let format = engine.setup.builder.packageFormats.format(of: name) else { continue }
            guard engine.reading != nil else {
                failure = failure ?? engine.obstacle
                continue
            }
            do throws(Reason) {
                let found = try await describe([(source, format)], with: engine, ofGames: description.map { [source.rawValue: $0.title] } ?? [:]).first ?? nil
                description = description ?? found
            } catch {
                failure = error
            }
        }
        if description == nil, let failure { throw failure }
        return description
    }

    /// An engine that finds another game in a file than was read before would build that one, so for it the file is unread. Which of one game's packages it names first, and their versions, are its own way of reading.
    private func describe(_ sources: [(digest: Digest, format: PackageFormat)], with engine: HostedEngine, ofGames known: [String: TitleID]) async throws(Reason) -> [SourceDescription?] {
        guard let commit = engine.reading else { return [] }
        let control = layout.staged.appending(path: "control-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: control) }
        let read = try await engine.setup.builder.describe(try sources.map { source throws(Reason) in PackageSource(url: try location(of: source.digest), format: source.format) }, at: commit, control: control)
        let found = zip(sources, read).map { source, description -> SourceDescription? in
            guard let description, let title = known[source.digest.rawValue], title != description.title else { return description }
            log.problem("describe engine=\(engine.id.rawValue) reads=\(description.title.rawValue) known=\(title.rawValue)")
            return nil
        }
        let shown = try database.reading { db in
            try Set(ControlRow.fetchAll(db).map(\.source))
        }
        for (source, description) in zip(sources.map(\.digest), found) {
            try database.writing { db in try SourceEngineRow(source: source.rawValue, engine: engine.id.rawValue, reads: description != nil).save(db) }
            if let banner = description?.banner, let title = description?.title {
                let stored = try layout.chunks.adopt(banner)
                try await offer(stored: stored)
                try database.writing { db in try ShopArtRow(title: title.rawValue, kind: .banner, stored: stored.rawValue).save(db) }
            }
            guard !shown.contains(source.rawValue), let images = description?.covers else { continue }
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

    static let shopLanguage = "en-US"

    func shopArt() throws(Reason) -> [String: [ArtKind: CoverImage]] {
        let offered = try offeredImages()
        var art: [String: [ArtKind: CoverImage]] = [:]
        for row in try storedShopArt() {
            guard let stored = row.stored.map({ Digest($0) }), let fileID = offered[stored] else { continue }
            art[row.title, default: [:]][row.kind] = CoverImage(digest: fileID, size: try layout.chunks.size(of: stored))
        }
        return art
    }

    func shopCover(of title: TitleID) throws(Reason) -> URL? {
        guard let stored = try storedShopArt().first(where: { $0.title == title.rawValue && $0.kind == .cover })?.stored else { return nil }
        return try layout.chunks.url(of: Digest(stored))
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

    private func storedShopArt() throws(Reason) -> [ShopArtRow] {
        try database.reading { db in try ShopArtRow.filter(Column("stored") != nil).fetchAll(db) }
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
