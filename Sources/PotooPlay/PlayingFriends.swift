import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

struct PlayingFriends: Sendable {
    let directory: FriendDirectory
    let events: @Sendable () -> AsyncStream<BurrowEvent>

    func current() async -> [SessionFriend] {
        await MainActor.run { directory.friends.map(Self.friend) }
    }

    func changes() -> AsyncStream<Void> {
        let events = events()
        return AsyncStream { continuation in
            let task = Task {
                for await event in events where Self.changesFriends(event) {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func friend(_ person: Person) -> SessionFriend {
        SessionFriend(person: PersonRef(person.id), name: person.displayName, online: person.presence.isOnline)
    }

    static func changesFriends(_ event: BurrowEvent) -> Bool {
        switch event {
        case .friendAccepted, .friendRemoved, .profileChanged, .presenceChanged: true
        default: false
        }
    }
}
