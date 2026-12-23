import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooInterface
import PotooTestSupport
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct KeptStatusTests {
    let fake = FakeBurrow(.fresh("Mira"))
    let kind = StatusKind<PlayingStatus>(PlayingStatus.self)
    let playing = PlayingStatus(title: "0100000000010000", gameName: "Puzzle Game", since: Date(timeIntervalSince1970: 0))

    var data: AppData { fake.burrow.data }

    @Test func aStatusBurrowDidntTakeIsTriedAgain() async throws {
        let kept = KeptStatus(kind, in: data, every: .milliseconds(5))
        #expect(await !kept.show(playing))
        try await data.register(DataKinds.all)
        for await entries in data.entries(of: kind) where entries.map(\.value) == [playing] { break }
        try await eventually { await !kept.show(playing) }
        #expect(await kept.show(nil))
    }

    @Test func aStatusIsSaidAgainWhileItHolds() async throws {
        try await data.register(DataKinds.all)
        let kept = KeptStatus(kind, in: data, every: .milliseconds(5))
        #expect(await kept.show(playing))
        var updates: Set<Date> = []
        for await entries in data.entries(of: kind) {
            updates.formUnion(entries.map(\.updated))
            if updates.count >= 3 { break }
        }
        await kept.show(nil)
        for await entries in data.entries(of: kind) {
            #expect(entries.isEmpty)
            break
        }
    }

    @Test func whatAnEarlierRunLeftIsWithdrawnByTheFirstNothing() async throws {
        try await data.register(DataKinds.all)
        try await data.publish(playing, as: kind)
        #expect(await KeptStatus(kind, in: data).show(nil))
        for await entries in data.entries(of: kind) {
            #expect(entries.isEmpty)
            break
        }
    }
}
