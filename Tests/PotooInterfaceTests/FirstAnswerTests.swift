import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FirstAnswerTests {
    @Test func theFirstAnswerCountsAndTheOthersAreTold() async {
        let wait = FirstAnswer<Int>()
        #expect(wait.settle(.success(1)))
        #expect(!wait.settle(.failure(.roomClosed)))
        #expect(await wait.outcome(within: .seconds(30), late: .roomUnreachable) == .success(1))
    }

    @Test func aLimitEndsItsOwnWaitOnly() async {
        let first = FirstAnswer<Int>()
        #expect(await first.outcome(within: .milliseconds(1), late: .roomUnreachable) == .failure(.roomUnreachable))
        let second = FirstAnswer<Int>()
        async let outcome = second.outcome(within: .seconds(30), late: .roomUnreachable)
        #expect(!first.settle(.success(1)))
        second.settle(.success(2))
        #expect(await outcome == .success(2))
    }

    @Test func cancellingEndsTheWaitAtOnce() async {
        let wait = FirstAnswer<Int>()
        let waiting = Task { await wait.outcome(within: .seconds(30), late: .roomUnreachable) }
        waiting.cancel()
        #expect(await waiting.value == .failure(.cancelled))
    }
}
