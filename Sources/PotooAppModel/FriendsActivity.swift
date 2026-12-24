import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class FriendsActivity {
    public static let week: TimeInterval = 7 * 24 * 60 * 60

    public struct Now: Identifiable, Hashable, Sendable {
        public let person: Person
        public let title: TitleID
        public let gameName: String
        public let since: Date
        /// False for a room whose game hasn't come up yet; `since` is then when the room opened.
        public let isPlaying: Bool
        public let room: PotooInterface.FriendRoom?
        public let canJoin: Bool

        public var id: PersonID { person.id }
    }

    public struct Weekly: Identifiable, Hashable, Sendable {
        public let title: TitleID
        public let gameName: String
        public let friends: [PersonID]
        public let last: Date

        public var id: TitleID { title }
    }

    public let friends: FriendsModel
    public let library: LibraryModel
    public private(set) var activity: [PersonID: Set<FriendActivity>] = [:]

    private static let kind = GrowingSet<FriendActivity>(FriendActivity.self)

    public init(friends: FriendsModel, library: LibraryModel) {
        self.friends = friends
        self.library = library
    }

    public var playingNow: [Now] {
        let owned = Set(library.games.map(\.id))
        let now = friends.sections.flatMap(\.rows).compactMap { row in
            Self.now(row) { owned.contains($0.pass.title) || friends.gamesToJoinWith[$0.host] != nil }
        }
        return now.sorted { lhs, rhs in
            lhs.canJoin != rhs.canJoin ? lhs.canJoin : lhs.since > rhs.since
        }
    }

    static func now(_ row: FriendRow, hasGameFor: (PotooInterface.FriendRoom) -> Bool) -> Now? {
        if let playing = row.playing {
            let room = row.room?.pass.title == playing.title ? row.room : nil
            return Now(person: row.person, title: playing.title, gameName: playing.gameName, since: playing.since, isPlaying: true, room: room, canJoin: row.canJoin && room.map(hasGameFor) ?? false)
        }
        guard let room = row.room else { return nil }
        return Now(person: row.person, title: room.pass.title, gameName: room.pass.gameName, since: room.since, isPlaying: room.phase == .playing, room: room, canJoin: row.canJoin && hasGameFor(room))
    }

    public func playedThisWeek(now: Date = .now) -> [Weekly] {
        let since = now.addingTimeInterval(-Self.week)
        var byTitle: [TitleID: (name: String, friends: [PersonID: Date])] = [:]
        for (person, records) in activity {
            for record in records where record.kind == .startedPlaying && record.at > since && record.at <= now {
                var entry = byTitle[record.title] ?? (record.gameName, [:])
                entry.friends[person] = max(entry.friends[person] ?? .distantPast, record.at)
                byTitle[record.title] = entry
            }
        }
        let weekly = byTitle.map { title, entry in
            Weekly(title: title, gameName: entry.name, friends: entry.friends.sorted { $0.value > $1.value }.map(\.key), last: entry.friends.values.max() ?? since)
        }
        return weekly.sorted { lhs, rhs in
            lhs.friends.count != rhs.friends.count ? lhs.friends.count > rhs.friends.count : lhs.last > rhs.last
        }
    }

    public func follow() async {
        async let rows: Void = friends.follow()
        let burrow = friends.burrow
        let changed = burrow.data.others(changing: Self.kind)
        for person in burrow.friends.directory.friends.map(\.id) { await load(person) }
        for await person in changed { await load(person) }
        await rows
    }

    private func load(_ person: PersonID) async {
        let burrow = friends.burrow
        guard person != burrow.identity.me, let records = try? await burrow.data.of(person).elements(in: Self.kind) else { return }
        activity[person] = records
    }
}
