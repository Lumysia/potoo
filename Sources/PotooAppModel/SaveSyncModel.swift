import Foundation
import Observation
import PotooInterface

/// The place a player's saves sync with, for every page that shows it or lets them choose.
@Observable
public final class SaveSyncModel {
    public private(set) var state: SaveSyncState?
    public private(set) var isWorking = false
    public var failure: Reason?

    private let sync: any SaveSync
    @ObservationIgnored private var reloads = 0

    init(sync: any SaveSync) {
        self.sync = sync
    }

    /// Nil before the first look and when nothing is chosen.
    public var choice: SaveSyncChoice? { state?.choice }
    public var trouble: Reason? { state?.trouble }
    public var offersICloud: Bool { state?.offersICloud ?? false }
    public var isNotSetUp: Bool { state.map { $0.choice == nil } ?? false }

    /// Whether syncing waits for the player: nothing is chosen, or something is wrong that doesn't pass by itself.
    public var needsPerson: Bool { isNotSetUp || trouble.map { !$0.isPassing } ?? false }

    public func reload() async {
        reloads += 1
        let mine = reloads, found = await sync.state()
        if mine == reloads { state = found }
    }

    /// Goes on when the page that asked for it closes.
    public func choose(_ target: SaveSyncTarget) async {
        guard !isWorking else { return }
        isWorking = true
        failure = nil
        await Task {
            failure = await attempt { try await self.sync.choose(target) }
            await reload()
            isWorking = false
        }.value
    }
}

private extension Reason {
    var isPassing: Bool {
        switch code {
        case Reason.cloudUnavailable.code: !["account", "container"].contains(details["step"])
        case Reason.saveFolderDisconnected.code, Reason.offline.code: true
        default: false
        }
    }
}
