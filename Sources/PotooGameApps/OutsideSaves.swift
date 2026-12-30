import Foundation
import PotooInterface
import PotooNxnative

/// How an engine's saves lie in files that come from elsewhere or leave Potoo.
package protocol OutsideSaves: Sendable {
    /// `title` is the game when the files don't name it.
    func saves(in source: URL, of title: TitleID?) -> [OutsideSave]
    /// Where a save lies in the folder a player takes away, so that `saves` finds it again.
    func path(of copies: SaveCopies, _ kind: SaveKind) -> String
}

package struct OutsideSave: Hashable, Sendable {
    package var title: TitleID?
    package var player: String?
    /// What lies at the top of the save, by the names it has there.
    package var pieces: [URL]

    package init(title: TitleID?, player: String? = nil, pieces: [URL]) {
        self.title = title
        self.player = player
        self.pieces = pieces
    }

    func stage(in staging: URL, digest: (URL) async throws(Reason) -> Digest?) async throws(Reason) -> FoundSave? {
        let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true), save = SaveCopy.save(in: folder)
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: save, withIntermediateDirectories: true)
            for piece in pieces { try manager.copyItem(at: piece, to: save.appendingPathComponent(piece.lastPathComponent)) }
        } catch {
            try? manager.removeItem(at: folder)
            throw Reason(error)
        }
        let files = FolderStamp(save)
        guard let saved = files.latest, let digest = try await digest(save) else {
            try? manager.removeItem(at: folder)
            return nil
        }
        return FoundSave(title: title, source: .files, player: player, digest: digest, saved: saved, bytes: files.bytes, folder: folder)
    }
}

extension SaveCopies {
    func lay(as outside: any OutsideSaves, in folder: URL) throws(Reason) {
        do {
            for (kind, copy) in folders {
                let target = folder.appendingPathComponent(outside.path(of: self, kind), isDirectory: true)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: SaveCopy.save(in: copy), to: target)
            }
        } catch {
            throw Reason(error)
        }
    }
}
