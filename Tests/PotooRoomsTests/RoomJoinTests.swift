import BurrowCore
import PotooInterface
import Testing
@testable import PotooRooms

@Suite struct RoomJoinTests {
    @Test func aJoinThatNeverAnswersEndsWithTheHostUnreachable() async {
        await #expect(throws: Reason.roomUnreachable) {
            _ = try await RoomsModule.join("room", within: .milliseconds(50)) { () async throws(BurrowError) in
                try? await Task.sleep(for: .seconds(3600))
                throw .unreachable
            }
        }
    }

    @Test func cancellingTheLaunchEndsTheWait() async {
        let (asked, asks) = AsyncStream.makeStream(of: Void.self)
        let joining = Task {
            try await RoomsModule.join("room", within: .seconds(3600)) { () async throws(BurrowError) in
                asks.finish()
                try? await Task.sleep(for: .seconds(3600))
                throw .unreachable
            }
        }
        for await _ in asked {}
        joining.cancel()
        await #expect(throws: Reason.cancelled) { _ = try await joining.value }
    }

    @Test func burrowsRefusalIsTheReason() async {
        await #expect(throws: Reason(BurrowError.notAllowed)) {
            _ = try await RoomsModule.join("room", within: .seconds(3600)) { () async throws(BurrowError) in throw .notAllowed }
        }
    }
}
