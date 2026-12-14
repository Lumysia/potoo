import Foundation
import PotooInterface

/// The game's friend list in a room (`DM_ONLINE_FRIENDS`): every other seat, as in this room,
/// one line each of account, status 2, not a favourite, and the name its game shows. The engine
/// reads the file at every call, so rewriting it follows the seat table while the game runs.
enum RoomFriends {
    static let nicknameBytes = 32
    static let inRoom = 2

    static func text(_ online: OnlineParameters) -> String {
        online.seats.seats.filter { $0.number != online.seat }.map { seat in
            [seat.account, String(inRoom), "0", nickname(seat.name)].joined(separator: "\t") + "\n"
        }.joined()
    }

    static func write(_ online: OnlineParameters, to url: URL) throws(Reason) {
        do {
            try Data(text(online).utf8).write(to: url, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    /// A name as the engine takes it: no tabs or line breaks, at most 32 bytes of UTF-8, cut
    /// between characters.
    static func nickname(_ name: String) -> String {
        var kept = ""
        for character in name where !character.isNewline && character != "\t" {
            guard kept.utf8.count + String(character).utf8.count <= nicknameBytes else { break }
            kept.append(character)
        }
        return kept
    }
}
