import enum BurrowCore.BurrowEvent
import class BurrowCore.FriendDirectory
import struct BurrowCore.Person
import Foundation
import PotooInterface

/// The playing identity's friends as games see them, read from Burrow's friend directory, and
/// a nudge each time one is added, removed, renamed, or comes online or goes.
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
        SessionFriend(person: PersonID(person.id.description), name: person.displayName, online: person.presence.isOnline)
    }

    static func changesFriends(_ event: BurrowEvent) -> Bool {
        switch event {
        case .friendAccepted, .friendRemoved, .profileChanged, .presenceChanged: true
        default: false
        }
    }
}
