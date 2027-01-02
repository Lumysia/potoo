import Foundation
import GRDB
import PotooInterface

/// A game file no engine has read.
struct UnreadFile: Hashable {
    enum Outcome: Hashable {
        case untried
        /// No engine that takes it was ready.
        case held
        case failed(Reason)
    }

    var file: PackageFile
    var outcome = Outcome.untried

    var failure: Reason? {
        if case .failed(let reason) = outcome { reason } else { nil }
    }
}

extension BuildService {
    /// Looks at the folders and reads what is new in them. A look that finds nothing new reports
    /// and logs nothing new: the host watches the folders it writes to.
    @discardableResult
    public func scan(_ folders: [URL], excluding: [URL] = [], progress: (@Sendable ([GameFolderReport]) async -> Void)? = nil) async throws(Reason) -> [GameFolderReport] {
        let paths = folders.map { GameFolderList.normalized($0.path) }
        try library.writing { db in try SourceFileRow.filter(!paths.contains(Column("folder"))).deleteAll(db) }
        let described = Set(try library.reading { db in try String.fetchAll(db, sql: "SELECT digest FROM source") })
        let formats = engines.reduce(into: Set<PackageFormat>()) { $0.formUnion($1.setup.builder.packageFormats) }
        var pending: [(folder: Int, file: PackageFile, digest: String?)] = []
        var refused: [Int: Reason] = [:]
        for (index, folder) in folders.enumerated() where FolderPresence.of(folder) == .connected {
            var found: [PackageFile]
            do throws(Reason) {
                found = try GameFolders.packages(in: folder, formats: formats, excluding: excluding + [layout.root])
            } catch {
                refused[index] = error
                continue
            }
            let known = try library.reading { db in try SourceFileRow.filter(found.map(\.url.path).contains(Column("path"))).fetchAll(db) }
            let rows = Dictionary(known.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            found = found.filter { file in
                let isRead = rows[file.url.path].map { $0.size == file.size && $0.modified == file.modified && described.contains($0.digest) } ?? false
                return isRead || mayBeGame(file)
            }
            try library.writing { [found] db in
                try SourceFileRow.filter(Column("folder") == paths[index] && !found.map(\.url.path).contains(Column("path"))).deleteAll(db)
            }
            for file in found {
                let row = rows[file.url.path].flatMap { $0.size == file.size && $0.modified == file.modified ? $0 : nil }
                if let row, described.contains(row.digest) { continue }
                pending.append((index, file, row?.digest))
            }
        }
        unread = Dictionary(pending.map { entry in
            let path = entry.file.url.path
            if let before = unread[path], before.file == entry.file { return (path, before) }
            return (path, UnreadFile(file: entry.file))
        }, uniquingKeysWith: { first, _ in first })
        let fresh = Set(pending.map(\.file).filter { isDue($0) })
        var waiting = Dictionary(grouping: pending.filter { fresh.contains($0.file) }, by: \.folder).mapValues(\.count)
        if let progress { await progress(try reports(for: paths, waiting: waiting, refused: refused)) }
        var reported = ContinuousClock.now
        for (index, file, known) in pending {
            if Task.isCancelled { throw Reason.cancelled }
            do throws(Reason) {
                let digest = try await read(file, in: paths[index], known: known.map { Digest($0) })
                try await keep(digest, named: file.url.lastPathComponent, size: file.size)
                unread[file.url.path] = nil
            } catch {
                if error == .cancelled { throw error }
                unread[file.url.path]?.outcome = obstacle(to: file.url.lastPathComponent) == nil ? .failed(error) : .held
            }
            if fresh.contains(file) { waiting[index, default: 1] -= 1 }
            if let progress, ContinuousClock.now - reported > .seconds(1) {
                reported = ContinuousClock.now
                await progress(try reports(for: paths, waiting: waiting, refused: refused))
            }
        }
        logProblems(of: paths, refused: refused)
        wantShopArt.yield()
        return try reports(for: paths, waiting: [:], refused: refused)
    }

    private func mayBeGame(_ file: PackageFile) -> Bool {
        guard !others.contains(file) else { return false }
        let mayBe = engines.contains { engine in
            engine.setup.builder.packageFormats.format(of: file.url.lastPathComponent).map { engine.setup.builder.mayRead(PackageSource(url: file.url, format: $0)) } ?? false
        }
        if !mayBe { others.insert(file) }
        return mayBe
    }

    /// Whether reading the file now may end otherwise than the last time.
    private func isDue(_ file: PackageFile) -> Bool {
        switch unread[file.url.path]?.outcome {
        case .untried: true
        case .held: obstacle(to: file.url.lastPathComponent) == nil
        case .failed, nil: false
        }
    }

    private func logProblems(of folders: [String], refused: [Int: Reason]) {
        var lines = refused.map { "phase=scan folder=\($0) reason=\($1.logged)" }
        for (index, folder) in folders.enumerated() {
            let reasons = unread.filter { GameFolderList.covers(folder, $0.key) }.compactMap { ($0.value.failure ?? obstacle(to: $0.value.file.url.lastPathComponent))?.logged }
            lines += Dictionary(grouping: reasons, by: \.self).map { "phase=scan folder=\(index) files=\($1.count) reason=\($0)" }
        }
        for line in lines.sorted() where !scanProblems.contains(line) { Log("host").problem(line) }
        scanProblems = Set(lines)
    }

    /// Why nothing can be built from a file of this name yet; nil when an engine that takes it is
    /// ready and none waits for its owner.
    func obstacle(to name: String) -> Reason? {
        let takers = engines.filter { $0.setup.builder.traits.buildsOn.contains(.current) && $0.setup.builder.packageFormats.format(of: name) != nil }
        if let waits = takers.first(where: { $0.current == nil && $0.setup.setting != .off }) { return waits.obstacle }
        return takers.contains { $0.current != nil } ? nil : takers.first?.obstacle
    }

    /// The games in the host's files that `games` leaves out, each once and with its reason.
    func waitingGames(besides games: [HostGame], among sources: [SourceRow], named: [String: LocalizedText]) -> [WaitingGame] {
        var told = Set(games.flatMap(\.name.values.values).map(Self.nameKey))
        let listed = Set(games.map(\.title.rawValue))
        let read = Dictionary(grouping: sources) { $0.title ?? "" }.sorted { $0.key < $1.key }.compactMap { title, rows -> WaitingGame? in
            guard !listed.contains(title), let base = rows.last(where: { $0.kind == .base }) else { return nil }
            let off = engines.first { $0.setup.setting == .off && $0.setup.builder.packageFormats.format(of: base.name) != nil }?.obstacle
            return WaitingGame(name: Self.name(of: base, updates: rows, in: named), reason: obstacle(to: base.name) ?? off ?? .noEngineForDevice)
        }
        let files = unread.sorted { $0.key < $1.key }.map { path, file in
            let name = (path as NSString).lastPathComponent
            return WaitingGame(name: Self.fileName(name), reason: obstacle(to: name) ?? file.failure ?? .gameFileNotRead)
        }
        return (read + files).filter { game in
            let names = Set(game.name.values.values.map(Self.nameKey).filter { !$0.isEmpty })
            defer { told.formUnion(names) }
            return told.isDisjoint(with: names)
        }
    }

    private func read(_ file: PackageFile, in folder: String, known: Digest?) async throws(Reason) -> Digest {
        if let known { return known }
        let digest = try await Self.hash(file.url)
        try library.writing { db in
            try SourceFileRow(path: file.url.path, folder: folder, size: file.size, modified: file.modified, digest: digest.rawValue).save(db)
        }
        return digest
    }

    private func keep(_ digest: Digest, named name: String, size: Int64) async throws(Reason) {
        guard try library.reading({ db in try SourceRow.fetchOne(db, key: digest.rawValue) }) == nil else { return }
        let description = try await describe(digest, named: name)
        let row = SourceRow(digest: digest, size: size, name: name, description: description)
        try library.writing { db in
            if try SourceRow.fetchOne(db, key: digest.rawValue) == nil { try row.insert(db) }
        }
    }

    @concurrent private static func hash(_ file: URL) async throws(Reason) -> Digest {
        try Digest.sha256(ofFile: file)
    }

    private func reports(for folders: [String], waiting: [Int: Int], refused: [Int: Reason]) throws(Reason) -> [GameFolderReport] {
        try library.reading { db in
            try folders.enumerated().map { index, folder in
                let known = try String.fetchAll(db, SourceFileRow.filter(Column("folder") == folder).select(Column("path")).order(Column("path")))
                let missed = unread.keys.filter { GameFolderList.covers(folder, $0) }.sorted()
                let problem = refused[index] ?? (known + missed).lazy.compactMap { self.obstacle(to: ($0 as NSString).lastPathComponent) }.first ?? missed.lazy.compactMap { self.unread[$0]?.failure }.first
                let files = try SourceFileRow.filter(Column("folder") == folder).fetchCount(db)
                let games = try Int.fetchOne(db, sql: """
                    SELECT COUNT(DISTINCT source.title) FROM sourceFile JOIN source ON source.digest = sourceFile.digest
                    WHERE sourceFile.folder = ? AND source.kind = 'base'
                    """, arguments: [folder]) ?? 0
                return GameFolderReport(path: folder, files: files, games: games, pending: waiting[index] ?? 0, problem: problem)
            }
        }
    }

    func location(of source: Digest) throws(Reason) -> URL {
        if layout.sources.contains(source) { return try layout.sources.url(of: source) }
        let files = try library.reading { db in try SourceFileRow.filter(Column("digest") == source.rawValue).order(Column("path")).fetchAll(db) }
        guard let file = files.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw Reason.notFound.with(["source": source.rawValue])
        }
        return URL(filePath: file.path)
    }

    func readableSources() throws(Reason) -> Set<String> {
        let frozen = (try? FileManager.default.contentsOfDirectory(atPath: layout.sources.folder.path)) ?? []
        let files = try library.reading { db in try SourceFileRow.fetchAll(db) }
        let present = Dictionary(grouping: files, by: \.folder).filter { FolderPresence.of(URL(filePath: $0.key, directoryHint: .isDirectory)) == .connected }
        let inFolders = present.values.joined().filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.digest)
        return Set(frozen.map { "sha256:" + $0 }).union(inFolders)
    }

    func freeze(_ sources: Set<Digest>) throws(Reason) {
        for source in sources where !layout.sources.contains(source) {
            let files = try library.reading { db in try SourceFileRow.filter(Column("digest") == source.rawValue).order(Column("path")).fetchAll(db) }
            for file in files where FileManager.default.fileExists(atPath: file.path) {
                if try layout.sources.add(URL(filePath: file.path)) == source { break }
                try library.writing { db in try SourceFileRow.filter(key: file.path).deleteAll(db) }
            }
        }
    }
}
