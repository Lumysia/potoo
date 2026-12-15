import Foundation
import Observation
import PotooInterface

/// The Home tab: a few of the player's own games worth a look now, what else they played
/// lately, and their friends. Everything is derived from the library's and friends' models.
@Observable
public final class HomeModel {
    public static let featureLimit = 5
    public static let continuePlayingLimit = 12
    public static let friendLimit = 24

    public let library: LibraryModel
    public let friends: FriendsModel?

    public init(library: LibraryModel, friends: FriendsModel?) {
        self.library = library
        self.friends = friends
    }

    public var features: [Feature] {
        let rooms = friendsPlaying.compactMap { activity in
            activity.canJoin ? activity.row.room.map { Feature.OpenRoom(room: $0, host: activity.row.person.displayName) } : nil
        }
        return Feature.pick(from: library.games, rooms: rooms, limit: Self.featureLimit)
    }

    /// The games played most recently that the cards above don't already show, so no game is
    /// on Home twice.
    public var continuePlaying: [Game] {
        Feature.recentlyPlayed(library.games, besides: features, limit: Self.continuePlayingLimit)
    }

    /// Friends who are playing or have a room open, those whose room the player can join first.
    public var friendsPlaying: [FriendPlaying] {
        guard let friends else { return [] }
        let games = Dictionary(library.games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return friends.sections.flatMap(\.rows)
            .filter { $0.status == .playing || $0.room != nil }
            .map { row in FriendPlaying(row: row, game: (row.room?.pass.title ?? row.person.playing?.title).flatMap { games[$0] }) }
            .sorted { $0.canJoin && !$1.canJoin }
    }

    /// The friends who aren't playing or hosting, those online first, as the Friends tab orders
    /// them.
    public var otherFriends: [FriendRow] {
        guard let friends else { return [] }
        let playing = Set(friendsPlaying.map(\.id))
        return Array(friends.sections.flatMap(\.rows).filter { !playing.contains($0.id) }.prefix(Self.friendLimit))
    }

    public func follow() async {
        await friends?.follow()
    }
}

/// One of the cards at the top of Home: a game and why it is shown now.
public struct Feature: Identifiable, Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        case room(OpenRoom)
        case lastPlayed(Date)
        case updated
        case added
        case preparing
    }

    public enum Action: Hashable, Sendable {
        case join(RoomPass)
        case play
        case showDetail
    }

    public struct OpenRoom: Hashable, Sendable {
        public var room: FriendRoom
        public var host: String

        public init(room: FriendRoom, host: String) {
            self.room = room
            self.host = host
        }
    }

    public let game: Game
    public let reason: Reason

    public var id: TitleID { game.id }

    public var action: Action {
        if case .room(let open) = reason { return .join(open.room.pass) }
        return game.install.launch.isAvailable ? .play : .showDetail
    }

    /// Up to `limit` games, each once under its first reason: a friend's room the player can
    /// join, the game played last, a new version waiting for its first start, a game installed
    /// and never started, one being prepared, then the other games played most recently.
    static func pick(from games: [Game], rooms: [OpenRoom], limit: Int) -> [Feature] {
        let byTitle = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byName = games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let recent = recentlyPlayed(games).map { Feature(game: $0, reason: .lastPlayed($0.lastPlayed ?? .distantPast)) }
        var candidates = rooms.sorted { $0.room.since > $1.room.since }.compactMap { open in
            byTitle[open.room.pass.title].map { Feature(game: $0, reason: .room(open)) }
        }
        candidates += recent.prefix(1)
        candidates += byName.filter(\.isUpdateWaiting).map { Feature(game: $0, reason: .updated) }
        candidates += byName.filter(\.isNewlyInstalled).map { Feature(game: $0, reason: .added) }
        candidates += byName.filter { $0.install.preparation != nil }.map { Feature(game: $0, reason: .preparing) }
        candidates += recent.dropFirst()
        var picked: [Feature] = []
        for feature in candidates where picked.count < limit && !picked.contains(where: { $0.id == feature.id }) {
            picked.append(feature)
        }
        return picked
    }

    static func recentlyPlayed(_ games: [Game]) -> [Game] {
        games.filter { $0.lastPlayed != nil }.sorted(by: LibraryModel.Order.recent.areInIncreasingOrder)
    }

    static func recentlyPlayed(_ games: [Game], besides features: [Feature], limit: Int) -> [Game] {
        let featured = Set(features.map(\.id))
        return Array(recentlyPlayed(games).filter { !featured.contains($0.id) }.prefix(limit))
    }
}

/// A friend who is playing or has a room open, with the player's own copy of that game if they
/// have it.
public struct FriendPlaying: Identifiable, Hashable, Sendable {
    public let row: FriendRow
    public let game: Game?

    public var id: FriendRow.ID { row.id }
    public var canJoin: Bool { row.canJoin && game != nil }
}

extension Game {
    /// A new version is installed and waits for its first start, with the previous one kept.
    var isUpdateWaiting: Bool { install.awaitingFirstLaunch && install.fallback != nil }
    /// Installed and never started on this device.
    var isNewlyInstalled: Bool { isInstalled && install.awaitingFirstLaunch && install.fallback == nil && lastPlayed == nil }
}
