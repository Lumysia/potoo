import Foundation
import PotooInterface

/// The one player whose online identity is being set up before they are added, noted on disk
/// before anything of theirs is. If the app ends in between, exactly that player is undone and
/// no other folder is ever guessed at.
nonisolated struct UnfinishedPlayer: Sendable {
    let file: URL

    init(root: URL) {
        file = root.appendingPathComponent("player-being-added")
    }

    func note(_ player: PlayerID) throws(Reason) {
        do {
            try Data(player.rawValue.utf8).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    /// Undoes the noted player unless they were added after all. When the players can't be read
    /// or undoing fails, the note stays for the next time.
    func settle(players: any Players, undo: (PlayerID) async throws(Reason) -> Void) async throws(Reason) {
        guard let noted = try? String(contentsOf: file, encoding: .utf8) else { return }
        let isName = !noted.isEmpty && noted.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        if isName, try await !players.all().contains(where: { $0.id.rawValue == noted }) { try await undo(PlayerID(noted)) }
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            throw Reason(error)
        }
    }
}
