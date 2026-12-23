import PotooInterface
import Testing

@concurrent private func elsewhere() async {}

private actor Module {
    private static let log = Log("test")
    private var steps = 0

    func attempted() async -> Int {
        await Self.log.attempt("leave the actor") { await elsewhere() }
        preconditionIsolated()
        steps += 1
        return steps
    }

    func inTurn(_ turns: Turns<Everything>) async -> Int {
        await turns.take(.everything) { await elsewhere() }
        preconditionIsolated()
        steps += 1
        return steps
    }
}

struct LogTests {
    @Test func `an actor is back on itself after a step that left it`() async {
        #expect(await Module().attempted() == 1)
        #expect(await Module().inTurn(Turns()) == 1)
    }
}
