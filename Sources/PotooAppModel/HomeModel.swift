import Foundation
import Observation
import PotooInterface

/// The Home tab: a few of the player's own games worth a look now and what else they played
/// lately. Everything is derived from the library's and friends' models.
@Observable
public final class HomeModel {
    public static let featureLimit = 5
    public static let continuePlayingLimit = 12

    public let library: LibraryModel
    public let friends: FriendsModel?

    public init(library: LibraryModel, friends: FriendsModel?) {
        self.library = library
        self.friends = friends
    }

    public var features: [Feature] {
        Feature.pick(from: library.games, rooms: joinableRooms, limit: Self.featureLimit)
    }

    /// Friends' rooms with a free seat for a game the player has.
    private var joinableRooms: [Feature.OpenRoom] {
        guard let friends else { return [] }
        let owned = Set(library.games.map(\.id))
        return friends.sections.flatMap(\.rows).compactMap { row in
            guard row.canJoin, let room = row.room, owned.contains(room.pass.title) else { return nil }
            return Feature.OpenRoom(room: room, host: row.person.displayName)
        }
    }

    /// The games played most recently that the cards above don't already show, so no game is
    /// on Home twice.
    public var continuePlaying: [Game] {
        Feature.recentlyPlayed(library.games, besides: features, limit: Self.continuePlayingLimit)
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
        case stop(isStoppable: Bool)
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
        return switch game.mainAction {
        case .play: .play
        case .stop(let isStoppable): .stop(isStoppable: isStoppable)
        case .install, .view: .showDetail
        }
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

extension Game {
    /// A new version is installed and waits for its first start, with the previous one kept.
    var isUpdateWaiting: Bool { install.awaitingFirstLaunch && install.fallback != nil }
    /// Installed and never started on this device.
    var isNewlyInstalled: Bool { isInstalled && install.awaitingFirstLaunch && install.fallback == nil && lastPlayed == nil }
}
