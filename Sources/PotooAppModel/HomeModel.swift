import Foundation
import Observation
import PotooInterface

@Observable
public final class HomeModel {
    public static let featureLimit = 5
    public static let continuePlayingLimit = 12

    public let library: LibraryModel

    public init(library: LibraryModel) {
        self.library = library
    }

    public var features: [Feature] {
        Feature.pick(from: library.games, limit: Self.featureLimit)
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
    }

    public enum Action: Hashable, Sendable {
        case play
        case stop(isStoppable: Bool)
        case showDetail
    }

    public let game: Game
    public let reason: Reason

    public var id: TitleID { game.id }

    public var action: Action {
        switch game.mainAction {
        case .play: .play
        case .stop(let isStoppable): .stop(isStoppable: isStoppable)
        case .install, .view: .showDetail
        }
    }

    static func pick(from games: [Game], limit: Int) -> [Feature] {
        let byName = games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let recent = recentlyPlayed(games).map { Feature(game: $0, reason: .lastPlayed($0.lastPlayed ?? .distantPast)) }
        var candidates = Array(recent.prefix(1))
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
