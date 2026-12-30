import Foundation
import PotooGameApps
import PotooInterface
import PotooPSP

/// Saves as a memory stick holds them: a folder for each in `PSP/SAVEDATA`, its name starting with
/// the disc id of its game.
struct PSPSaves: OutsideSaves {
    static let stick = "PSP/SAVEDATA"
    private static let header = "PARAM.SFO", installed = "GAME", depth = 7

    func path(of copies: SaveCopies, _ kind: SaveKind) -> String {
        "\(copies.title.rawValue)/\(Self.folderName(copies.player))/\(Self.stick)"
    }

    func saves(in source: URL, of title: TitleID?) -> [OutsideSave] {
        let folders = Self.folders(in: source)
        let taken = folders.compactMap(Self.takenAway)
        guard taken.isEmpty else { return taken }
        let games = Dictionary(grouping: folders.filter(Self.isSave)) { Self.title(of: $0) }
        if let title, let pieces = games.first?.value, games.count == 1 { return [OutsideSave(title: title, pieces: pieces)] }
        return games.map { game, pieces in OutsideSave(title: game ?? title, pieces: pieces) }
            .sorted { ($0.title?.rawValue ?? "~") < ($1.title?.rawValue ?? "~") }
    }

    /// A whole stick under its game and its player, which is how Potoo lays them out. It keeps saves that carry another
    /// game's id or none.
    private static func takenAway(_ folder: URL) -> OutsideSave? {
        guard folder.path.hasSuffix("/\(stick)") else { return nil }
        let player = folder.deletingLastPathComponent().deletingLastPathComponent()
        let title = TitleID(player.deletingLastPathComponent().lastPathComponent)
        guard GamePlatform.psp.has(title) else { return nil }
        let pieces = children(of: folder)
        return pieces.isEmpty ? nil : OutsideSave(title: title, player: player.lastPathComponent, pieces: pieces)
    }

    static func kept(in stick: URL) -> [URL] { children(of: stick).filter(isSave) }

    /// Data a game installed has the same header, in `PSP/GAME`.
    private static func isSave(_ folder: URL) -> Bool {
        folder.deletingLastPathComponent().lastPathComponent != installed && FileManager.default.fileExists(atPath: folder.appendingPathComponent(header).path)
    }

    private static func title(of save: URL) -> TitleID? {
        let code = save.lastPathComponent.prefix(9).uppercased()
        return PSPCode.isDisc(code) ? GamePlatform.psp.title(code) : nil
    }

    private static func folderName(_ player: String) -> String {
        let name = String(player.map { "/\\:".contains($0) ? "-" : $0 }.drop { $0 == "." })
        return name.isEmpty ? "Player" : name
    }

    private static func folders(in source: URL) -> [URL] {
        var found: [URL] = []
        func walk(_ folder: URL, _ level: Int) {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return }
            found.append(folder)
            guard level < depth else { return }
            for child in children(of: folder) { walk(child, level + 1) }
        }
        walk(source, 0)
        return found
    }

    private static func children(of folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
            .map { folder.appendingPathComponent($0) }
    }
}
