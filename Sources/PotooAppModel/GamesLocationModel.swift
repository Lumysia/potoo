import Foundation
import Observation
import PotooInterface

/// Settings' games location: where the games are, and moving them after the person's yes. It
/// belongs to the device, not to a player, so it lasts while the player's part closes for a move.
@Observable
public final class GamesLocationModel {
    public private(set) var location: GamesLocation?
    /// The move waiting for the person's yes.
    public var proposed: GamesMove?
    public var failure: Reason?

    private let storage: any GamesStorage
    @ObservationIgnored var move: ((URL?) async -> Reason?)?

    init(storage: any GamesStorage) {
        self.storage = storage
    }

    /// Reads the location now and again whenever a drive comes or goes.
    public func follow() async {
        let changes = storage.changes()
        await reload()
        for await _ in changes { await reload() }
    }

    /// Asks what moving to `folder` (nil: the default) would do; the answer waits in `proposed`
    /// for a yes. Nothing waits when the games are there already.
    public func choose(_ folder: URL?) async {
        do throws(Reason) {
            proposed = try await storage.plan(to: folder)
        } catch {
            failure = error
        }
    }

    /// The yes to `proposed`.
    public func confirm() async {
        guard let proposed, let move else { return }
        self.proposed = nil
        failure = await move(proposed.chosen)
        await reload()
    }

    private func reload() async {
        location = await storage.location()
    }
}

/// A move of the games under way, for the screen shown while it runs.
@Observable
public final class GamesMoving {
    public let plan: GamesMove
    public private(set) var movedBytes: Int64 = 0
    public private(set) var isCancelling = false
    @ObservationIgnored var task: Task<Reason?, Never>?

    init(plan: GamesMove) {
        self.plan = plan
    }

    /// Stops the move; the games stay where they were.
    public func cancel() {
        isCancelling = true
        task?.cancel()
    }

    func report(_ bytes: Int64) {
        movedBytes = max(movedBytes, bytes)
    }
}
