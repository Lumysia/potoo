import BurrowCore
import PotooBurrow
import PotooInterface
import Testing

struct BurrowReasonsTests {
    @Test func aFailureKeepsTheWordsOfWhateverFailedAndAnAnswerHasNone() {
        let refused = "Nostr: relay.example: Connection refused"
        #expect(BurrowError.finderUnreachable(refused).raw == refused)
        #expect(Reason(burrow: .finderUnreachable(refused)).details["error"] == refused)
        #expect(BurrowError.unreachable.raw == "Burrow: unreachable")
        #expect(BurrowError.notFound.raw == nil)
    }
}
