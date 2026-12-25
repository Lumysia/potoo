import Foundation
import Observation
import PotooInterface

@Observable
public final class HomeModel {
    public static let featureLimit = 5
    public static let continuePlayingLimit = 12

    public let library: LibraryModel
    public let play: PlayModel

    public init(library: LibraryModel, play: PlayModel) {
        self.library = library
        self.play = play
    }

    public var features: [Feature] {
        Feature.pick(from: library.games, now: play.now, limit: Self.featureLimit)
    }

    public var continuePlaying: [Game] {
        Feature.recentlyPlayed(library.games, besides: features, limit: Self.continuePlayingLimit)
    }
}

public struct Feature: Identifiable, Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        case lastPlayed(Date)
        case updated
        case added
        case preparing
        case now(NowPlaying)
    }

    public enum Action: Hashable, Sendable {
        case play
        case stop(isStoppable: Bool)
        case showDetail
        case bringForward
        case showRoom(RoomRef)
    }

    public let game: Game
    public let reason: Reason

    public var id: TitleID { game.id }

    public var action: Action {
        if case .now(let now) = reason {
            if now.isRunning { return .bringForward }
            if let room = now.room { return .showRoom(room.id) }
        }
        return switch game.mainAction {
        case .play: .play
        case .stop(let isStoppable): .stop(isStoppable: isStoppable)
        case .install, .view: .showDetail
        }
    }

    /// The main action already opens the game's page, so a second way there would only repeat it.
    public var hasDetailsButton: Bool { action != .showDetail }

    private static func reason(_ usual: Reason, for game: Game) -> Reason {
        if case .now = usual { return usual }
        return game.install.preparation == nil ? usual : .preparing
    }

    static func pick(from games: [Game], now: NowPlaying? = nil, limit: Int) -> [Feature] {
        let byName = games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let recent = recentlyPlayed(games).map { Feature(game: $0, reason: .lastPlayed($0.lastPlayed ?? .distantPast)) }
        var candidates = now.flatMap { now in games.first { $0.id == now.title }.map { [Feature(game: $0, reason: .now(now))] } } ?? []
        candidates += recent.prefix(1)
        candidates += byName.filter(\.isUpdateWaiting).map { Feature(game: $0, reason: .updated) }
        candidates += byName.filter(\.isNewlyInstalled).map { Feature(game: $0, reason: .added) }
        candidates += byName.filter { $0.install.preparation != nil }.map { Feature(game: $0, reason: .preparing) }
        candidates += recent.dropFirst()
        var picked: [Feature] = []
        for feature in candidates where picked.count < limit && !picked.contains(where: { $0.id == feature.id }) {
            picked.append(Feature(game: feature.game, reason: reason(feature.reason, for: feature.game)))
        }
        return picked
    }

    public static func chosen(_ current: TitleID?, in features: [Feature], started: TitleID? = nil) -> TitleID? {
        let ids = features.map(\.id)
        if let started, ids.contains(started) { return started }
        if let current, ids.contains(current) { return current }
        return ids.first
    }

    public static func position(of chosen: TitleID?, in features: [Feature]) -> Int {
        features.firstIndex { $0.id == chosen } ?? 0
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
    var isUpdateWaiting: Bool { install.awaitingFirstLaunch && install.fallback != nil }
    var isNewlyInstalled: Bool { isInstalled && install.awaitingFirstLaunch && install.fallback == nil && lastPlayed == nil }
}
