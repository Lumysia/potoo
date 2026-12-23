import Foundation
import PotooInterface

/// The amiibo collection as files the engine's reader takes (`Amiibo/<name>.bin` in the shared
/// files) and the catalog fetched from a public database into this device's caches.
public actor ConsoleAmiibo: AmiiboLibrary {
    static let folderName = "Amiibo"
    static let fileExtension = "bin"

    private let files: any SharedFiles
    private let cache: URL
    private let web: WebSource
    private let now: @Sendable () -> Date
    private var loaded: (figures: [AmiiboFigure], uses: AmiiboSource.Uses)?

    /// `cache` holds this device's copy of the database; it can be deleted at any time.
    public init(files: any SharedFiles, cache: URL, web: WebSource = .live, now: @escaping @Sendable () -> Date = { Date() }) {
        self.files = files
        self.cache = cache
        self.web = web
        self.now = now
    }

    public func collection() async throws(Reason) -> [StoredAmiibo] {
        let folder = try await folder()
        let known = Dictionary(catalog().figures.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let found: [URL]
        do {
            found = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        } catch {
            throw Self.unreadable(Reason(error))
        }
        let amiibo = found.compactMap { file -> (StoredAmiibo, Date)? in
            guard file.pathExtension.lowercased() == Self.fileExtension, let image = try? Data(contentsOf: file), let figure = AmiiboDump.figure(of: image) else { return nil }
            let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let name = known[figure]?.name ?? file.deletingPathExtension().lastPathComponent
            return (StoredAmiibo(id: file.lastPathComponent, name: name, file: file, figure: known[figure]), used)
        }
        return amiibo.sorted { ($0.1, $1.0.id) > ($1.1, $0.0.id) }.map(\.0)
    }

    public func catalog(for title: TitleID?) async -> AmiiboCatalog {
        let catalog = catalog()
        let checked = SourceStamp.read(stamp(AmiiboSource.figures))?.checked
        let forGame = title.flatMap { catalog.uses.figures[$0] } ?? []
        return AmiiboCatalog(figures: catalog.figures, forGame: forGame, games: catalog.uses.games, checked: checked)
    }

    public func fetchCatalog(anew: Bool) async throws(Reason) {
        var changed = false
        for name in [AmiiboSource.figures, AmiiboSource.games] {
            let stamp = SourceStamp.read(stamp(name))
            let copy = copy(name)
            let held = FileManager.default.fileExists(atPath: copy.path)
            if !anew, held, stamp?.isFresh(at: now()) == true { continue }
            let answer = try await web.get(AmiiboSource.base.appendingPathComponent(name), held ? stamp?.mark : nil)
            do {
                try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
                var mark = stamp?.mark
                if case .file(let data, let newMark) = answer {
                    try data.write(to: copy, options: .atomic)
                    mark = newMark
                    changed = true
                }
                try SourceStamp(mark: mark, checked: now()).write(self.stamp(name))
            } catch {
                throw Reason(error)
            }
        }
        if changed { loaded = nil }
    }

    public func add(_ figure: AmiiboFigure.ID) async throws(Reason) -> StoredAmiibo {
        if let known = try await collection().first(where: { $0.figure?.id == figure }) { return known }
        guard let found = catalog().figures.first(where: { $0.id == figure }), let image = AmiiboDump.make(figure: figure) else { throw .notFound }
        let details = [found.series, figure].filter { !$0.isEmpty }
        let names = [found.name] + details.map { "\(found.name) (\($0))" }
        return try await store(image, named: names, figure: found, shown: found.name)
    }

    public func add(file: URL) async throws(Reason) -> StoredAmiibo {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, AmiiboDump.sizes.contains(size),
              let image = try? Data(contentsOf: file), let figure = AmiiboDump.figure(of: image) else { throw .notAmiibo }
        let found = catalog().figures.first { $0.id == figure }
        let stem = file.deletingPathExtension().lastPathComponent
        return try await store(image, named: [stem, "\(stem) (\(figure))"], figure: found, shown: found?.name ?? stem)
    }

    public func remove(_ amiibo: StoredAmiibo.ID) async throws(Reason) {
        let file = try await folder().appendingPathComponent(amiibo)
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            throw Reason(error)
        }
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        [LaunchOverlay(entry: "amiibo", role: .amiibo, location: try await folder())]
    }

    public func used(_ amiibo: StoredAmiibo.ID) async {
        guard let folder = try? await folder() else { return }
        try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: folder.appendingPathComponent(amiibo).path)
    }

    /// Keeps an image under the first of `stems` no file in the collection already has: a figure
    /// is named as players know it, and only a clash with another file adds what tells them apart,
    /// at last a number. The name is picked and written in one step, so no file is ever replaced.
    private func store(_ image: Data, named stems: [String], figure: AmiiboFigure?, shown: String) async throws(Reason) -> StoredAmiibo {
        let folder = try await folder()
        let name: String
        do {
            let taken = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { $0.lowercased() })
            name = Self.freeName(stems, taken: taken)
            try image.write(to: folder.appendingPathComponent(name), options: .atomic)
        } catch {
            throw Reason(error)
        }
        await used(name)
        return StoredAmiibo(id: name, name: shown, file: folder.appendingPathComponent(name), figure: figure)
    }

    private func folder() async throws(Reason) -> URL {
        do throws(Reason) {
            return try await files.folder(Self.folderName)
        } catch {
            throw Self.unreadable(error)
        }
    }

    private static func unreadable(_ reason: Reason) -> Reason {
        reason == .cancelled ? reason : Reason.amiiboUnreadable.with(["cause": reason.code])
    }

    private static func freeName(_ stems: [String], taken: Set<String>) -> String {
        var names = stems.map(fileName)
        var number = 2
        while true {
            if let free = names.first(where: { !taken.contains($0.lowercased()) }) { return free }
            names = [fileName("\(stems[stems.count - 1]) \(number)")]
            number += 1
        }
    }

    private func catalog() -> (figures: [AmiiboFigure], uses: AmiiboSource.Uses) {
        if let loaded { return loaded }
        let figures = (try? Data(contentsOf: copy(AmiiboSource.figures))).map(AmiiboSource.figures) ?? []
        let uses = (try? Data(contentsOf: copy(AmiiboSource.games))).map(AmiiboSource.uses) ?? AmiiboSource.Uses()
        if !figures.isEmpty { loaded = (figures, uses) }
        return (figures, uses)
    }

    private func copy(_ name: String) -> URL {
        cache.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
    }

    private func stamp(_ name: String) -> URL {
        copy(name).appendingPathExtension("stamp")
    }

    /// A file name for the collection: the name with what a path or a cloud folder can't hold taken out.
    static func fileName(_ stem: String) -> String {
        let cleaned = String(stem.map { "/\\:".contains($0) || $0.isNewline ? " " : $0 }).trimmingCharacters(in: .whitespaces)
        return "\(cleaned.isEmpty || cleaned.hasPrefix(".") ? "amiibo" + cleaned : cleaned).\(fileExtension)"
    }
}
