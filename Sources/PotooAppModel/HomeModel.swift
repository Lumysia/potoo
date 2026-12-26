import Foundation
import Observation
import PotooInterface

@Observable
public final class HomeModel {
    public static let featureLimit = 5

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
        Feature.onHome(library.games, besides: features)
    }
}

public struct Feature: Identifiable, Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        case lastPlayed(Date)
        case updated
        case added
        case preparing
        case now(NowPlaying)
        case notPlayed
    }

    public let game: Game
    public let reason: Reason

    public var id: TitleID { game.id }

    public var action: Game.MainAction {
        let now: NowPlaying? = if case .now(let now) = reason { now } else { nil }
        let action = game.mainAction(now: now)
        return action == .install ? .view : action
    }

    public var hasDetailsButton: Bool { action != .view }

    private static func reason(_ usual: Reason, for game: Game) -> Reason {
        if case .now = usual { return usual }
        return game.install.preparation == nil ? usual : .preparing
    }

    static func pick(from games: [Game], now: NowPlaying? = nil, limit: Int) -> [Feature] {
        let named = byName(games)
        let recent = recentlyPlayed(games).map { Feature(game: $0, reason: .lastPlayed($0.lastPlayed ?? .distantPast)) }
        var candidates = now.flatMap { now in games.first { $0.id == now.title }.map { [Feature(game: $0, reason: .now(now))] } } ?? []
        candidates += recent.prefix(1)
        candidates += named.filter(\.isUpdateWaiting).map { Feature(game: $0, reason: .updated) }
        candidates += named.filter(\.isNewlyInstalled).map { Feature(game: $0, reason: .added) }
        candidates += named.filter { $0.install.preparation != nil }.map { Feature(game: $0, reason: .preparing) }
        candidates += recent.dropFirst()
        candidates += notPlayed(named).map { Feature(game: $0, reason: .notPlayed) }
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

    static func byName(_ games: [Game]) -> [Game] {
        games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func notPlayed(_ games: [Game]) -> [Game] {
        games.filter { $0.isInstalled && $0.lastPlayed == nil }
    }

    static func onHome(_ games: [Game], besides features: [Feature]) -> [Game] {
        let featured = Set(features.map(\.id))
        return (recentlyPlayed(games) + notPlayed(byName(games))).filter { !featured.contains($0.id) }
    }
}

extension Game {
    var isUpdateWaiting: Bool { install.awaitingFirstLaunch && install.fallback != nil }
    var isNewlyInstalled: Bool { isInstalled && install.awaitingFirstLaunch && install.fallback == nil && lastPlayed == nil }
}
