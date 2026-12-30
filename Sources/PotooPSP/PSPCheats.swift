import Foundation
import PotooInterface

/// The cheats a player has for a PSP game, in the one file PPSSPP reads them from. There is no
/// collection to look them up at, so all of them are the player's own.
public actor PSPCheats: CheatLibrary {
    private static let folderName = "Cheats"

    private let files: any SharedFiles

    public init(files: any SharedFiles) {
        self.files = files
    }

    public func cheats(of title: TitleID, build: GameBuildID) async throws(Reason) -> CheatList {
        guard let disc = PSPCode.disc(of: title) else { return Self.shown([]) }
        return Self.shown(try PSPCheatFile(contentsOf: Self.file(disc, in: try await files.folder(Self.folder(of: title)))).choices)
    }

    public func fetch(_ title: TitleID, anew: Bool) async throws(Reason) {}

    public func turn(_ cheat: Cheat.ID, on: Bool, of title: TitleID, build: GameBuildID) async throws(Reason) {
        try await change(title) { file throws(Reason) in
            guard let index = file.index(of: cheat) else { throw .notFound }
            file.entries[index].isOn = on
        }
    }

    public func save(_ draft: CheatDraft, replacing: Cheat.ID?, of title: TitleID, build: GameBuildID) async throws(Reason) {
        let written = try PSPCheatFile.entries(name: draft.name, code: draft.code)
        try await change(title) { file throws(Reason) in
            var written = written, place = file.entries.count
            if let replacing {
                guard let index = file.index(of: replacing) else { throw .notFound }
                written[0].isOn = file.entries.remove(at: index).isOn
                place = index
            }
            let names = file.entries.map(\.name) + written.map(\.name)
            guard Set(names).count == Set(file.entries.map(\.name)).count + written.count else { throw .cheatNameTaken }
            file.entries.insert(contentsOf: written, at: place)
        }
    }

    public func remove(_ cheat: Cheat.ID, of title: TitleID, build: GameBuildID) async throws(Reason) {
        try await change(title) { file throws(Reason) in
            guard let index = file.index(of: cheat) else { throw .notFound }
            file.entries.remove(at: index)
        }
    }

    /// The folder even without a cheat in it, so that the first one written during a game reaches it.
    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        guard PSPCode.disc(of: title) != nil else { return [] }
        return [LaunchOverlay(entry: "cheats", role: .cheats, location: try await files.folder(Self.folder(of: title)))]
    }

    private func change(_ title: TitleID, _ work: (inout PSPCheatFile) throws(Reason) -> Void) async throws(Reason) {
        guard let disc = PSPCode.disc(of: title) else { throw Reason.unsupported.with(["cheats": "homebrew"]) }
        let place = Self.file(disc, in: try await files.folderToChange(Self.folder(of: title)))
        var file = try PSPCheatFile(contentsOf: place)
        try work(&file)
        do {
            try Data(file.text(for: disc).utf8).write(to: place, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    private static func shown(_ choices: [(id: Cheat.ID, entry: PSPCheatFile.Entry)]) -> CheatList {
        CheatList(cheats: choices.map { id, entry in
            Cheat(id: id, name: entry.name, isOn: entry.isOn, isOwn: true, code: entry.lines.joined(separator: "\n"))
        }, hasCollections: false, codeExample: PSPCheatFile.example)
    }

    private static func folder(of title: TitleID) -> String { "\(folderName)/\(title)" }

    private static func file(_ disc: String, in folder: URL) -> URL { folder.appendingPathComponent("\(disc).ini") }
}
