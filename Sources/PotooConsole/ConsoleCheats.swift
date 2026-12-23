import Foundation
import PotooInterface

/// Cheats in the form the engine reads: per game one folder with a `<build>.txt` cheat file for
/// each build and the player's choices beside it in `<build>.enabled`. The engine's file is
/// joined from others of the same format: each collection's copy in `collections/<id>/`, merged
/// in the collections' order, and `own/<build>.txt`, what the player wrote. Each collection's
/// folder also keeps its versions map and a stamp for each file fetched.
public actor ConsoleCheats: CheatLibrary {
    static let folderName = "Cheats"
    private static let ownFolder = "own"
    private static let collectionsFolder = "collections"
    private static let versionsName = "versions.json"

    private let files: any SharedFiles
    private let web: WebSource
    private let now: @Sendable () -> Date

    public init(files: any SharedFiles, web: WebSource = .live, now: @escaping @Sendable () -> Date = { Date() }) {
        self.files = files
        self.web = web
        self.now = now
    }

    public func cheats(of title: TitleID, build: GameBuildID) async throws(Reason) -> CheatList {
        let folder = try await folder(of: title)
        let name = BuildName.of(build)
        let fromCollections = CheatCollection.all.map { ($0, Self.read(name, of: $0, in: folder)) }
        let own = Self.read(name, in: Self.ownFolder(folder))
        let on = Self.choices(in: Self.engineFile(name, "enabled", in: folder))
        let joined = CheatFile.joined(collection: CheatFile.merged(fromCollections.map(\.1)), own: own)
        let cheats = joined.choices.map { choice in
            Cheat(
                id: choice.key, name: ButtonGlyphs.spelledOut(choice.entry.name), isOn: on.contains(choice.key),
                isOwn: own.entries.contains(choice.entry), code: choice.entry.code
            )
        }
        return CheatList(
            cheats: cheats,
            checked: checked(in: folder),
            sources: fromCollections.filter { !$0.1.choices.isEmpty }.map(\.0.source),
            otherBuilds: otherBuilds(than: name, in: folder)
        )
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {
        let folder = try await folderToChange(of: title)
        let due = CheatCollection.all.flatMap { collection in
            CheatCollection.Document.allCases.map { (collection: collection, document: $0, stamp: SourceStamp.read(Self.stampFile($0, of: collection, in: folder))) }
        }.filter { anew || $0.stamp?.isFresh(at: now()) != true }
        let web = web
        let answers = await withTaskGroup(of: (Int, Result<WebAnswer, Reason>).self) { group in
            for (index, unit) in due.enumerated() {
                let url = unit.collection.url(of: unit.document, for: title)
                group.addTask {
                    do throws(Reason) {
                        return (index, .success(try await web.get(url, unit.stamp?.mark)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var answers: [Int: Result<WebAnswer, Reason>] = [:]
            for await (index, answer) in group { answers[index] = answer }
            return answers
        }
        var failure: Reason?
        var unreached: [(collection: CheatCollection, stamp: SourceStamp?)] = []
        for (index, unit) in due.enumerated() {
            do throws(Reason) {
                let answer = try (answers[index] ?? .failure(.cancelled)).get()
                try Self.store(answer, unit.document, of: unit.collection, title: title, stamp: unit.stamp, checked: now(), in: folder)
            } catch {
                if error.code == Reason.offline.code { unreached.append((unit.collection, unit.stamp)) }
                failure = failure ?? error
            }
        }
        try Self.attempt { for name in Self.builds(in: folder) { try Self.join(name, in: folder) } }
        if let failure {
            throw failure.code == Reason.offline.code ? failure.with(Self.unreached(unreached)) : failure
        }
    }

    private static func unreached(_ units: [(collection: CheatCollection, stamp: SourceStamp?)]) -> [String: String] {
        let names = CheatCollection.all.filter { collection in units.contains { $0.collection.id == collection.id } }.map(\.source.name)
        var details = ["sources": names.joined(separator: ", ")]
        if let kept = units.compactMap(\.stamp?.checked).min() { details["kept"] = String(Int(kept.timeIntervalSince1970)) }
        return details
    }

    public func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        let folder = try await folderToChange(of: title)
        let name = BuildName.of(build)
        let known = Self.joined(name, in: folder).choices.map(\.key)
        guard known.contains(cheat) else { throw .notFound }
        var chosen = Self.choices(in: Self.engineFile(name, "enabled", in: folder))
        if on { chosen.insert(cheat) } else { chosen.remove(cheat) }
        try Self.attempt { try Self.write(chosen, of: name, in: folder) }
    }

    public func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason) {
        var entry = try CheatFile.entry(name: draft.name, code: draft.code)
        let folder = try await folderToChange(of: title)
        let name = BuildName.of(build)
        var own = Self.read(name, in: Self.ownFolder(folder))
        let current = Self.joined(name, in: folder)
        let replaced = replacing.flatMap { id in current.choices.first { $0.key == id } }
        if replacing != nil, replaced == nil { throw .notFound }
        if let replaced, ButtonGlyphs.spelledOut(replaced.entry.name) == entry.name { entry.name = replaced.entry.name }
        let sameName = current.entries.filter { $0.name == entry.name }.count
        guard sameName == (replaced?.entry.name == entry.name ? 1 : 0) else { throw .cheatNameTaken }
        if let replaced, let index = own.entries.firstIndex(of: replaced.entry) {
            own.entries[index] = entry
        } else {
            own.entries.append(entry)
        }
        var chosen = Self.choices(in: Self.engineFile(name, "enabled", in: folder))
        try Self.attempt {
            try Self.write(own, name, in: Self.ownFolder(folder))
            try Self.join(name, in: folder)
            if let replaced, chosen.contains(replaced.key), !Self.joined(name, in: folder).choices.contains(where: { $0.key == replaced.key }) {
                chosen.remove(replaced.key)
                chosen.insert(entry.name)
            }
            try Self.write(chosen, of: name, in: folder)
        }
    }

    public func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason) {
        let folder = try await folderToChange(of: title)
        let name = BuildName.of(build)
        var own = Self.read(name, in: Self.ownFolder(folder))
        guard let choice = Self.joined(name, in: folder).choices.first(where: { $0.key == cheat }), let index = own.entries.firstIndex(of: choice.entry) else { throw .notFound }
        own.entries.remove(at: index)
        try Self.attempt {
            try Self.write(own, name, in: Self.ownFolder(folder))
            try Self.join(name, in: folder)
            try Self.write(Self.choices(in: Self.engineFile(name, "enabled", in: folder)), of: name, in: folder)
        }
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        let folder = try await folder(of: title)
        guard FileManager.default.fileExists(atPath: Self.engineFile(BuildName.of(build), "txt", in: folder).path) else { return [] }
        return [LaunchOverlay(entry: "cheats", role: .cheats, location: folder)]
    }

    private func folder(of title: TitleID) async throws(Reason) -> URL {
        do throws(Reason) {
            return try await files.folder("\(Self.folderName)/\(title)")
        } catch {
            throw Self.unreadable(error)
        }
    }

    private func folderToChange(of title: TitleID) async throws(Reason) -> URL {
        try await files.folderToChange("\(Self.folderName)/\(title)")
    }

    private static func unreadable(_ reason: Reason) -> Reason {
        reason == .cancelled ? reason : Reason.cheatsUnreadable.with(["cause": reason.code])
    }

    /// When every collection's files were last compared; nil while one never was.
    private func checked(in folder: URL) -> Date? {
        var oldest: Date?
        for collection in CheatCollection.all {
            for document in CheatCollection.Document.allCases {
                guard let checked = SourceStamp.read(Self.stampFile(document, of: collection, in: folder))?.checked else { return nil }
                oldest = min(oldest ?? checked, checked)
            }
        }
        return oldest
    }

    private func otherBuilds(than name: String, in folder: URL) -> [CheatBuild] {
        var versions: [String: Int64] = [:]
        var names: Set<String> = []
        for collection in CheatCollection.all {
            let place = Self.place(of: collection, in: folder)
            versions.merge(Self.versions(in: place)) { max($0, $1) }
            names.formUnion(Self.names(in: place).filter { !Self.read($0, in: place).choices.isEmpty })
        }
        names.remove(name)
        return names.map { CheatBuild(build: GameBuildID($0), version: versions[$0]) }.sorted { left, right in
            switch (left.version, right.version) {
            case (let a?, let b?) where a != b: a > b
            case (_?, nil): true
            case (nil, _?): false
            default: left.build.rawValue < right.build.rawValue
            }
        }
    }

    /// Keeps what a collection answered for one of its files, with a stamp of when and which copy.
    private static func store(_ answer: WebAnswer, _ document: CheatCollection.Document, of collection: CheatCollection, title: TitleID, stamp: SourceStamp?, checked: Date, in folder: URL) throws(Reason) {
        let place = place(of: collection, in: folder)
        var mark = stamp?.mark
        switch answer {
        case .unchanged:
            break
        case .missing:
            try attempt { try replace(document, with: nil, in: place) }
            mark = nil
        case .file(let data, let newMark):
            let content: Content? = switch document {
            case .cheats: CheatCollection.builds(in: data, of: title).map(Content.cheats)
            case .versions: CheatCollection.versions(in: data).map(Content.versions)
            }
            guard let content else { throw Reason.unexpected.with(["source": collection.id, "file": document.rawValue]) }
            try attempt { try replace(document, with: content, in: place) }
            mark = newMark
        }
        try attempt { try SourceStamp(mark: mark, checked: checked).write(stampFile(document, of: collection, in: folder)) }
    }

    private enum Content {
        case cheats([String: CheatFile])
        case versions([String: Int64])
    }

    /// Writes a collection's copy of one file whole, leaving nothing of the copy before it.
    private static func replace(_ document: CheatCollection.Document, with content: Content?, in place: URL) throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        switch document {
        case .cheats:
            let builds: [String: CheatFile] = if case .cheats(let builds) = content { builds } else { [:] }
            for name in names(in: place) where builds[name] == nil {
                try FileManager.default.removeItem(at: file(name, in: place))
            }
            for (name, cheats) in builds { try write(cheats, name, in: place) }
        case .versions:
            let file = place.appendingPathComponent(versionsName)
            if case .versions(let versions) = content {
                try JSONEncoder().encode(versions).write(to: file, options: .atomic)
            } else if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func place(of collection: CheatCollection, in folder: URL) -> URL {
        folder.appendingPathComponent(collectionsFolder, isDirectory: true).appendingPathComponent(collection.id, isDirectory: true)
    }

    private static func stampFile(_ document: CheatCollection.Document, of collection: CheatCollection, in folder: URL) -> URL {
        place(of: collection, in: folder).appendingPathComponent("\(document.rawValue).stamp")
    }

    private static func ownFolder(_ folder: URL) -> URL {
        folder.appendingPathComponent(ownFolder, isDirectory: true)
    }

    private static func engineFile(_ name: String, _ kind: String, in folder: URL) -> URL {
        folder.appendingPathComponent("\(name).\(kind)")
    }

    private static func file(_ name: String, in place: URL) -> URL {
        place.appendingPathComponent("\(name).txt")
    }

    private static func read(_ name: String, in place: URL) -> CheatFile {
        CheatFile((try? String(contentsOf: file(name, in: place), encoding: .utf8)) ?? "")
    }

    private static func read(_ name: String, of collection: CheatCollection, in folder: URL) -> CheatFile {
        read(name, in: place(of: collection, in: folder))
    }

    private static func versions(in place: URL) -> [String: Int64] {
        (try? Data(contentsOf: place.appendingPathComponent(versionsName))).flatMap { try? JSONDecoder().decode([String: Int64].self, from: $0) } ?? [:]
    }

    private static func joined(_ name: String, in folder: URL) -> CheatFile {
        let collections = CheatCollection.all.map { read(name, of: $0, in: folder) }
        return CheatFile.joined(collection: CheatFile.merged(collections), own: read(name, in: ownFolder(folder)))
    }

    private static func write(_ cheats: CheatFile, _ name: String, in place: URL) throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data(cheats.text.utf8).write(to: file(name, in: place), options: .atomic)
    }

    /// Writes the file the engine reads for a build, or takes it away when the build has no cheat left.
    private static func join(_ name: String, in folder: URL) throws {
        let joined = joined(name, in: folder)
        let file = engineFile(name, "txt", in: folder)
        if joined.entries.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        } else {
            try Data(joined.text.utf8).write(to: file, options: .atomic)
        }
    }

    /// The player's choices that still name a cheat of the build, in the file's order, written whole.
    private static func write(_ chosen: Set<String>, of name: String, in folder: URL) throws {
        let keys = joined(name, in: folder).choices.map(\.key).filter(chosen.contains)
        try Data(keys.map { $0 + "\n" }.joined().utf8).write(to: engineFile(name, "enabled", in: folder), options: .atomic)
    }

    /// Every build with a file anywhere in the game's folder: the engine's, the player's or a collection's.
    private static func builds(in folder: URL) -> Set<String> {
        var names = names(in: folder).union(names(in: ownFolder(folder)))
        for collection in CheatCollection.all { names.formUnion(self.names(in: place(of: collection, in: folder))) }
        return names
    }

    private static func names(in place: URL) -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? []
        return Set(files.filter { $0.pathExtension == "txt" }.map { $0.deletingPathExtension().lastPathComponent }.filter { BuildName.parse($0) == $0 })
    }

    private static func choices(in file: URL) -> Set<String> {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Set(text.split(whereSeparator: \.isNewline).map(String.init))
    }

    private static func attempt(_ work: () throws -> Void) throws(Reason) {
        do {
            try work()
        } catch {
            throw Reason(error)
        }
    }
}
