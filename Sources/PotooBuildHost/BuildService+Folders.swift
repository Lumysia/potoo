import Foundation
import GRDB
import PotooInterface

extension BuildService {
    /// Reads the host's game folders: every game file in them is read once where it is and
    /// described from its own content, a changed file is read again, and a file gone from a
    /// folder that is there is forgotten. A folder that isn't there or can't be listed keeps what
    /// was read from it, so a drive that comes back costs nothing. `progress` gets the folders' counts as they grow.
    @discardableResult
    public func scan(_ folders: [URL], excluding: [URL] = [], progress: (@Sendable ([GameFolderReport]) -> Void)? = nil) async throws(Reason) -> [GameFolderReport] {
        let paths = folders.map { GameFolderList.normalized($0.path) }
        try database.writing { db in try SourceFileRow.filter(!paths.contains(Column("folder"))).deleteAll(db) }
        let described = Set(try database.reading { db in try String.fetchAll(db, sql: "SELECT digest FROM source") })
        var pending: [(folder: Int, file: PackageFile, digest: String?)] = []
        for (index, folder) in folders.enumerated() where FolderPresence.of(folder) == .connected {
            guard let found = GameFolders.packages(in: folder, extensions: engine.packageExtensions, excluding: excluding + [layout.root]) else { continue }
            let known = try database.reading { db in try SourceFileRow.filter(found.map(\.url.path).contains(Column("path"))).fetchAll(db) }
            let rows = Dictionary(known.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            try database.writing { db in
                try SourceFileRow.filter(Column("folder") == paths[index] && !found.map(\.url.path).contains(Column("path"))).deleteAll(db)
            }
            for file in found {
                let row = rows[file.url.path].flatMap { $0.size == file.size && $0.modified == file.modified ? $0 : nil }
                if let row, described.contains(row.digest) { continue }
                pending.append((index, file, row?.digest))
            }
        }
        var waiting = Dictionary(grouping: pending, by: \.folder).mapValues(\.count)
        var reported = ContinuousClock.now
        for (index, file, known) in pending {
            if Task.isCancelled { throw Reason.cancelled }
            do throws(Reason) {
                let digest = try await read(file, in: paths[index], known: known.map { Digest($0) })
                try await keep(digest, named: file.url.lastPathComponent, size: file.size)
            } catch {
                if error == .cancelled { throw error }
                Log("host").problem("phase=scan folder=\(index) reason=\(error.logged)")
            }
            waiting[index, default: 1] -= 1
            if let progress, ContinuousClock.now - reported > .seconds(1) {
                reported = ContinuousClock.now
                progress(try reports(for: paths, waiting: waiting))
            }
        }
        return try reports(for: paths, waiting: [:])
    }

    private func read(_ file: PackageFile, in folder: String, known: Digest?) async throws(Reason) -> Digest {
        if let known { return known }
        let digest = try await Self.hash(file.url)
        try database.writing { db in
            try SourceFileRow(path: file.url.path, folder: folder, size: file.size, modified: file.modified, digest: digest.rawValue).save(db)
        }
        return digest
    }

    private func keep(_ digest: Digest, named name: String, size: Int64) async throws(Reason) {
        guard try database.reading({ db in try SourceRow.fetchOne(db, key: digest.rawValue) }) == nil else { return }
        let description = try await describe([digest]).first ?? nil
        let row = SourceRow(digest: digest.rawValue, size: size, name: name, importedAt: Date(), title: description?.title.rawValue, kind: description?.kind, version: description?.version)
        try database.writing { db in
            if try SourceRow.fetchOne(db, key: digest.rawValue) == nil { try row.insert(db) }
        }
    }

    @concurrent private static func hash(_ file: URL) async throws(Reason) -> Digest {
        try Digest.sha256(ofFile: file)
    }

    private func reports(for folders: [String], waiting: [Int: Int]) throws(Reason) -> [GameFolderReport] {
        try database.reading { db in
            try folders.enumerated().map { index, folder in
                let files = try SourceFileRow.filter(Column("folder") == folder).fetchCount(db)
                let games = try Int.fetchOne(db, sql: """
                    SELECT COUNT(DISTINCT source.title) FROM sourceFile JOIN source ON source.digest = sourceFile.digest
                    WHERE sourceFile.folder = ? AND source.kind = 'base'
                    """, arguments: [folder]) ?? 0
                return GameFolderReport(path: folder, files: files, games: games, pending: waiting[index] ?? 0)
            }
        }
    }

    /// Where a source's bytes can be read now: the host's frozen copy, else a game folder's file.
    func location(of source: Digest) throws(Reason) -> URL {
        if layout.sources.contains(source) { return try layout.sources.url(of: source) }
        let files = try database.reading { db in try SourceFileRow.filter(Column("digest") == source.rawValue).order(Column("path")).fetchAll(db) }
        guard let file = files.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw Reason.notFound.with(["source": source.rawValue])
        }
        return URL(filePath: file.path)
    }

    /// The sources whose bytes can be read now; the rest are known and wait for their drive.
    func readableSources() throws(Reason) -> Set<String> {
        let frozen = (try? FileManager.default.contentsOfDirectory(atPath: layout.sources.folder.path)) ?? []
        let files = try database.reading { db in try SourceFileRow.fetchAll(db) }
        let present = Dictionary(grouping: files, by: \.folder).filter { FolderPresence.of(URL(filePath: $0.key, directoryHint: .isDirectory)) == .connected }
        let inFolders = present.values.joined().filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.digest)
        return Set(frozen.map { "sha256:" + $0 }).union(inFolders)
    }

    /// Freezes the game-folder files a build is about to use, so the build reads exactly the
    /// bytes its manifest names whatever happens to the folder meanwhile. A file that changed
    /// since it was read is forgotten, and the next look at its folder reads it again.
    func freeze(_ sources: Set<Digest>) throws(Reason) {
        for source in sources where !layout.sources.contains(source) {
            let files = try database.reading { db in try SourceFileRow.filter(Column("digest") == source.rawValue).order(Column("path")).fetchAll(db) }
            for file in files where FileManager.default.fileExists(atPath: file.path) {
                if try layout.sources.add(URL(filePath: file.path)) == source { break }
                try database.writing { db in try SourceFileRow.filter(key: file.path).deleteAll(db) }
            }
        }
    }
}
