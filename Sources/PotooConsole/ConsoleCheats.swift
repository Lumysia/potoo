import Foundation
import PotooInterface

/// Cheats in the form the engine reads: per game one folder with a `<build>.txt` cheat file for
/// each build and the player's choices beside it in `<build>.enabled`. The engine's file is
/// joined from two others of the same format: `collection/<build>.txt`, fetched from a public
/// cheat collection (one JSON file per game with every build's cheats), and `own/<build>.txt`,
/// what the player wrote.
public actor ConsoleCheats: CheatLibrary {
    /// The collection each device fetches from: one file per game, named by its title id.
    public static let source = URL(string: "https://raw.githubusercontent.com/HamletDuFromage/switch-cheats-db/master/cheats/")!
    static let folderName = "Cheats"
    static let stampName = "source.json"

    private enum Part: String {
        case collection, own
    }

    private let files: any SharedFiles
    private let web: WebSource
    private let now: @Sendable () -> Date

    public init(files: any SharedFiles, web: WebSource = .live, now: @escaping @Sendable () -> Date = { Date() }) {
        self.files = files
        self.web = web
        self.now = now
    }

    public func cheats(of title: TitleID, build: GameBuildID) async -> CheatList {
        guard let folder = try? await folder(of: title) else { return CheatList() }
        let checked = SourceStamp.read(folder.appendingPathComponent(Self.stampName))?.checked
        let own = Self.read(.own, build, in: folder)
        let on = Self.choices(in: Self.file(build, "enabled", in: folder))
        let cheats = CheatFile.joined(collection: Self.read(.collection, build, in: folder), own: own).choices.map { choice in
            Cheat(
                id: choice.key, name: ButtonGlyphs.spelledOut(choice.entry.name), isOn: on.contains(choice.key),
                isOwn: own.entries.contains(choice.entry), code: choice.entry.code
            )
        }
        return CheatList(cheats: cheats, checked: checked)
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {
        let folder = try await folder(of: title)
        let stampFile = folder.appendingPathComponent(Self.stampName)
        let copies = folder.appendingPathComponent(Part.collection.rawValue, isDirectory: true)
        let stamp = FileManager.default.fileExists(atPath: copies.path) ? SourceStamp.read(stampFile) : nil
        if !anew, stamp?.isFresh(at: now()) == true { return }
        let answer = try await web.get(Self.source.appendingPathComponent("\(title.rawValue.uppercased()).json"), stamp?.mark)
        do {
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            var mark = stamp?.mark
            switch answer {
            case .unchanged:
                break
            case .missing:
                mark = nil
            case .file(let data, let newMark):
                guard let builds = OrderedValue(json: data) else { throw Reason.unexpected.with(["source": "cheats"]) }
                for build in builds.members where Self.isBuild(build.key) {
                    let text = build.value.members.compactMap { member -> String? in
                        if case .string(let text) = member.value { text } else { nil }
                    }.joined(separator: "\n")
                    try Data(text.utf8).write(to: copies.appendingPathComponent("\(build.key.uppercased()).txt"), options: .atomic)
                }
                mark = newMark
            }
            for build in Self.builds(in: folder) { try Self.join(build, in: folder) }
            try SourceStamp(mark: mark, checked: now()).write(stampFile)
        } catch {
            throw Reason(error)
        }
    }

    public func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        let folder = try await folder(of: title)
        let known = Self.joined(build, in: folder).choices.map(\.key)
        guard known.contains(cheat) else { throw .notFound }
        var chosen = Self.choices(in: Self.file(build, "enabled", in: folder))
        if on { chosen.insert(cheat) } else { chosen.remove(cheat) }
        try Self.attempt { try Self.write(chosen, of: build, in: folder) }
    }

    public func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason) {
        var entry = try CheatFile.entry(name: draft.name, code: draft.code)
        let folder = try await folder(of: title)
        var own = Self.read(.own, build, in: folder)
        let current = Self.joined(build, in: folder)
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
        var chosen = Self.choices(in: Self.file(build, "enabled", in: folder))
        try Self.attempt {
            try Self.write(own, .own, build, in: folder)
            try Self.join(build, in: folder)
            if let replaced, chosen.contains(replaced.key), !Self.joined(build, in: folder).choices.contains(where: { $0.key == replaced.key }) {
                chosen.remove(replaced.key)
                chosen.insert(entry.name)
            }
            try Self.write(chosen, of: build, in: folder)
        }
    }

    public func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason) {
        let folder = try await folder(of: title)
        var own = Self.read(.own, build, in: folder)
        guard let choice = Self.joined(build, in: folder).choices.first(where: { $0.key == cheat }), let index = own.entries.firstIndex(of: choice.entry) else { throw .notFound }
        own.entries.remove(at: index)
        try Self.attempt {
            try Self.write(own, .own, build, in: folder)
            try Self.join(build, in: folder)
            try Self.write(Self.choices(in: Self.file(build, "enabled", in: folder)), of: build, in: folder)
        }
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        guard let folder = try? await folder(of: title), FileManager.default.fileExists(atPath: Self.file(build, "txt", in: folder).path) else { return [] }
        return [LaunchOverlay(entry: "cheats", role: .cheats, location: folder)]
    }

    private func folder(of title: TitleID) async throws(Reason) -> URL {
        try await files.folder("\(Self.folderName)/\(title.rawValue.uppercased())")
    }

    /// The engine names a build's files by the first 16 digits of its build id, in capitals.
    private static func name(_ build: GameBuildID) -> String {
        build.rawValue.prefix(16).uppercased()
    }

    private static func file(_ build: GameBuildID, _ kind: String, in folder: URL) -> URL {
        folder.appendingPathComponent("\(name(build)).\(kind)")
    }

    private static func file(_ part: Part, _ build: GameBuildID, in folder: URL) -> URL {
        folder.appendingPathComponent(part.rawValue, isDirectory: true).appendingPathComponent("\(name(build)).txt")
    }

    private static func read(_ part: Part, _ build: GameBuildID, in folder: URL) -> CheatFile {
        CheatFile((try? String(contentsOf: file(part, build, in: folder), encoding: .utf8)) ?? "")
    }

    private static func joined(_ build: GameBuildID, in folder: URL) -> CheatFile {
        CheatFile.joined(collection: read(.collection, build, in: folder), own: read(.own, build, in: folder))
    }

    private static func write(_ cheats: CheatFile, _ part: Part, _ build: GameBuildID, in folder: URL) throws {
        let file = file(part, build, in: folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(cheats.text.utf8).write(to: file, options: .atomic)
    }

    /// Writes the file the engine reads for a build, or takes it away when the build has no cheat left.
    private static func join(_ build: GameBuildID, in folder: URL) throws {
        let joined = joined(build, in: folder)
        let file = file(build, "txt", in: folder)
        if joined.entries.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        } else {
            try Data(joined.text.utf8).write(to: file, options: .atomic)
        }
    }

    /// The player's choices that still name a cheat of the build, in the file's order, written whole.
    private static func write(_ chosen: Set<String>, of build: GameBuildID, in folder: URL) throws {
        let keys = joined(build, in: folder).choices.map(\.key).filter(chosen.contains)
        try Data(keys.map { $0 + "\n" }.joined().utf8).write(to: file(build, "enabled", in: folder), options: .atomic)
    }

    private static func builds(in folder: URL) -> Set<GameBuildID> {
        var builds: Set<GameBuildID> = []
        for part in [Part.collection, .own] {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(part.rawValue), includingPropertiesForKeys: nil)) ?? []
            builds.formUnion(files.map { GameBuildID($0.deletingPathExtension().lastPathComponent) }.filter { isBuild($0.rawValue) })
        }
        return builds
    }

    private static func isBuild(_ key: String) -> Bool {
        key.count == 16 && key.allSatisfy(\.isHexDigit)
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
