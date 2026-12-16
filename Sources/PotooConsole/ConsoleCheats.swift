import Foundation
import PotooInterface

/// Cheats in the form the engine reads: per game one folder with a `<build>.txt` cheat file for
/// each build and the player's choices beside it in `<build>.enabled`. The files come from a
/// public cheat collection, one JSON file per game with every build's cheats.
public actor ConsoleCheats: CheatLibrary {
    /// The collection each device fetches from: one file per game, named by its title id.
    public static let source = URL(string: "https://raw.githubusercontent.com/HamletDuFromage/switch-cheats-db/master/cheats/")!
    static let folderName = "Cheats"
    static let stampName = "source.json"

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
        guard let text = try? String(contentsOf: Self.file(build, "txt", in: folder), encoding: .utf8) else { return CheatList(checked: checked) }
        let on = Self.choices(in: Self.file(build, "enabled", in: folder))
        return CheatList(cheats: CheatFile(text).choices.map { Cheat(id: $0.key, name: ButtonGlyphs.spelledOut($0.name), isOn: on.contains($0.key)) }, checked: checked)
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {
        let folder = try await folder(of: title)
        let stampFile = folder.appendingPathComponent(Self.stampName)
        let stamp = SourceStamp.read(stampFile)
        if !anew, stamp?.isFresh(at: now()) == true { return }
        let answer = try await web.get(Self.source.appendingPathComponent("\(title.rawValue.uppercased()).json"), stamp?.mark)
        do {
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
                    try Data(text.utf8).write(to: folder.appendingPathComponent("\(build.key.uppercased()).txt"), options: .atomic)
                }
                mark = newMark
            }
            try SourceStamp(mark: mark, checked: now()).write(stampFile)
        } catch {
            throw Reason(error)
        }
    }

    public func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        let folder = try await folder(of: title)
        guard let text = try? String(contentsOf: Self.file(build, "txt", in: folder), encoding: .utf8) else { throw .notFound }
        let known = CheatFile(text).choices.map(\.key)
        guard known.contains(cheat) else { throw .notFound }
        let file = Self.file(build, "enabled", in: folder)
        var chosen = Self.choices(in: file)
        if on { chosen.insert(cheat) } else { chosen.remove(cheat) }
        do {
            try Data(known.filter(chosen.contains).map { $0 + "\n" }.joined().utf8).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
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
    private static func file(_ build: GameBuildID, _ kind: String, in folder: URL) -> URL {
        folder.appendingPathComponent("\(build.rawValue.prefix(16).uppercased()).\(kind)")
    }

    private static func isBuild(_ key: String) -> Bool {
        key.count == 16 && key.allSatisfy(\.isHexDigit)
    }

    private static func choices(in file: URL) -> Set<String> {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Set(text.split(whereSeparator: \.isNewline).map(String.init))
    }
}
