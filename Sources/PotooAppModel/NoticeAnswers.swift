import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

public enum NoticeAnswer: Hashable, Sendable {
    case open
    case reply(String)
    case markRead
    case accept
    case join

    /// Done without opening the app, so what it sends has to leave the device before the app
    /// stops running again.
    public var isDoneInBackground: Bool {
        switch self {
        case .reply, .markRead, .accept: true
        case .open, .join: false
        }
    }
}

extension AppModel {
    public func answer(_ answer: NoticeAnswer, link: URL?, action: URL?, overGame: Bool) async {
        let route = link.flatMap { try? AppRoute(url: $0) }
        switch answer {
        case .open:
            guard let route else { return }
            if overGame, play.now?.isRunning == true {
                await play.openOverlay(at: route.overlayPages)
            } else {
                open(route)
            }
        case .reply(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let scope = route?.conversation else { return }
            await act("reply") { burrow throws(BurrowError) in
                _ = try await burrow.conversations.send(Draft(.text(text)), to: scope)
                try await burrow.conversations.markRead(in: scope)
            }
        case .markRead:
            guard let scope = route?.conversation else { return }
            await act("mark-read") { burrow throws(BurrowError) in try await burrow.conversations.markRead(in: scope) }
        case .accept:
            guard case .friend(let person)? = route, let id = PersonID(person) else { return }
            await act("accept") { burrow throws(BurrowError) in try await burrow.friends.accept(id) }
        case .join:
            guard let action, case .join(let pass)? = try? AppRoute(url: action) else { return }
            open(.join(pass))
        }
    }

    private func act(_ operation: String, _ work: (Burrow) async throws(BurrowError) -> Void) async {
        guard let burrow = await identity.settled() else {
            Log("notices").problem("answer=\(operation) reason=\((identity.openingFailure ?? .noOnlineIdentity).logged)")
            return
        }
        await handingOver.prepare()
        do {
            try await work(burrow)
        } catch {
            Log("notices").problem("answer=\(operation) reason=\(Reason(burrow: error).logged)")
        }
    }
}
