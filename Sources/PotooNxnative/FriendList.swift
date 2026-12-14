import Foundation
import PotooInterface
import Synchronization

/// The game's friend list (`DM_ONLINE_FRIENDS`), one line each of account, status (0 offline,
/// 1 online, 2 in this room), favourite and the name the game shows: every other seat of the
/// room, then the playing identity's friends who aren't seated. Each friend's account is the
/// one their own game has, so a friend who joins the room is the same entry.
enum FriendList {
    static let nicknameBytes = 32

    enum Status: Int {
        case offline = 0
        case online = 1
        case inThisRoom = 2
    }

    static func text(friends: [SessionFriend], online: OnlineParameters?) -> String {
        let seats = online.map { online in online.seats.seats.filter { $0.number != online.seat } } ?? []
        let seated = Set(seats.map(\.account))
        let lines = seats.map { line($0.account, .inThisRoom, $0.name) }
            + friends.map { (LaunchEnvironment.networkAccount(of: $0.person), $0) }
            .filter { !seated.contains($0.0) }
            .map { line($0.0, $0.1.online ? .online : .offline, $0.1.name) }
        return lines.joined()
    }

    private static func line(_ account: String, _ status: Status, _ name: String) -> String {
        [account, String(status.rawValue), "0", nickname(name)].joined(separator: "\t") + "\n"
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

/// A running session's friend list file, kept to the latest friends and seat table. The engine
/// reads the file at every call, so a rewrite reaches the running game.
final class SessionFriends: Sendable {
    private struct State {
        var friends: [SessionFriend]
        var online: OnlineParameters?
    }

    let file: URL
    private let state: Mutex<State>

    init(file: URL, friends: [SessionFriend], online: OnlineParameters?) throws(Reason) {
        self.file = file
        state = Mutex(State(friends: friends, online: online))
        _ = try update { _ in true }
    }

    func friends(_ friends: [SessionFriend]) throws(Reason) {
        _ = try update { state in
            state.friends = friends
            return true
        }
    }

    /// False when the session is in no room.
    func seats(_ table: SeatTable) throws(Reason) -> Bool {
        try update { state in
            guard state.online != nil else { return false }
            state.online?.seats = table
            return true
        }
    }

    private func update(_ change: (inout State) -> Bool) throws(Reason) -> Bool {
        let file = file
        return try state.withLock { state throws(Reason) -> Bool in
            guard change(&state) else { return false }
            do {
                try Data(FriendList.text(friends: state.friends, online: state.online).utf8).write(to: file, options: .atomic)
            } catch {
                throw Reason(error)
            }
            return true
        }
    }
}
