import Foundation
import Observation
import PotooInterface

@Observable
public final class GamesLocationModel {
    public private(set) var location: GamesLocation?
    public private(set) var isMoving = false
    public var failure: Reason?

    private let storage: any GamesStorage
    @ObservationIgnored var move: ((URL?) async -> Reason?)?

    init(storage: any GamesStorage) {
        self.storage = storage
    }

    public func follow() async {
        let changes = storage.changes()
        await reload()
        for await _ in changes { await reload() }
    }

    public func choose(_ folder: URL?) async {
        guard !isMoving else { return }
        isMoving = true
        defer { isMoving = false }
        failure = nil
        failure = await attempt { () async throws(Reason) in
            guard let move else { throw Reason.unexpected.with(["step": "games-move-unavailable"]) }
            if let reason = await move(folder) { throw reason }
        }
        await reload()
    }

    private func reload() async {
        location = await storage.location()
    }
}

@Observable
public final class GamesMoving {
    public let plan: GamesMove
    public private(set) var movedBytes: Int64 = 0
    public private(set) var isCancelling = false
    @ObservationIgnored var task: Task<Reason?, Never>?

    init(plan: GamesMove) {
        self.plan = plan
    }

    public func cancel() {
        isCancelling = true
        task?.cancel()
    }

    func report(_ bytes: Int64) {
        movedBytes = max(movedBytes, bytes)
    }
}
