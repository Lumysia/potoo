import BurrowCore
import Foundation
import PotooInterface

extension RoomsModule {
    static let log = Log("rooms")

    /// Waits for Burrow to let this device into a room, up to `limit` or until the launch is
    /// cancelled. A room that lets it in after the wait ended is left at once.
    static func join(_ room: String, within limit: Duration, _ join: @escaping @Sendable () async throws(BurrowError) -> any JoinedRoom) async throws(Reason) -> any JoinedRoom {
        let started = ContinuousClock.now
        log.note("join room=\(room) phase=reaching limit-ms=\(limit.milliseconds)")
        let wait = FirstAnswer<any JoinedRoom>()
        Task {
            let result: Result<any JoinedRoom, Reason>
            do throws(BurrowError) {
                result = .success(try await join())
            } catch {
                result = .failure(Reason(error))
            }
            if !wait.settle(result), case .success(let late) = result {
                log.note("join room=\(room) phase=left-late ms=\((ContinuousClock.now - started).milliseconds)")
                await late.leave()
            }
        }
        let outcome = await wait.outcome(within: limit, late: .roomUnreachable)
        let elapsed = (ContinuousClock.now - started).milliseconds
        switch outcome {
        case .success:
            log.note("join room=\(room) phase=joined ms=\(elapsed)")
        case .failure(let reason):
            log.problem("join room=\(room) phase=failed reason=\(reason.code) ms=\(elapsed)")
        }
        return try outcome.get()
    }
}

extension RoomState.Kind {
    var logName: String {
        switch self {
        case .friends(.allFriends): "friends"
        case .friends(.inviteOnly): "invite-only"
        case .public: "public"
        }
    }
}
