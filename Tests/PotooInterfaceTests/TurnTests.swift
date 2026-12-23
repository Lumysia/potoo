import PotooInterface
import Synchronization
import Testing

private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var arrived = 0
    private var watchers: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func pass() async {
        arrived += 1
        let ready = watchers.filter { $0.count <= arrived }
        watchers.removeAll { $0.count <= arrived }
        ready.forEach { $0.continuation.resume() }
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func arrivals(_ count: Int) async {
        if arrived < count { await withCheckedContinuation { watchers.append((count, $0)) } }
    }
}

private final class Tally: Sendable {
    private let state = Mutex(0)
    var value: Int { state.withLock { $0 } }

    @discardableResult
    func add(_ amount: Int = 1) -> Int {
        state.withLock { state in
            state += amount
            return state
        }
    }

    func raise(to value: Int) {
        state.withLock { $0 = max($0, value) }
    }
}

private actor Counter {
    let turns = Turns<String>()
    var value = 0

    func add() async {
        await turns.take("value") {
            let before = value
            await Task.yield()
            value = before + 1
        }
    }
}

@Suite struct TurnTests {
    @Test func workUnderOneKeyRunsOneAtATime() async {
        let counter = Counter()
        await withTaskGroup { group in
            for _ in 0 ..< 200 { group.addTask { await counter.add() } }
        }
        #expect(await counter.value == 200)
    }

    @Test func anotherKeyDoesNotWait() async {
        let turns = Turns<Int>()
        let gate = Gate()
        let held = Task { await turns.take(1) { await gate.pass() } }
        await gate.arrivals(1)
        #expect(await turns.take(2) { true })
        await gate.open()
        await held.value
    }

    @Test func aFailurePassesTheTurnOn() async {
        let turns = Turns<Int>()
        await #expect(throws: Reason.busy) { try await turns.take(1) { () throws(Reason) in throw .busy } }
        #expect(await turns.take(1) { true })
    }
}

@Suite struct RoundTests {
    @Test func callsDuringARoundShareTheNextOne() async {
        let rounds = Rounds()
        let gate = Gate()
        let begun = Tally()
        let work: @Sendable () async -> Void = {
            begun.add()
            await gate.pass()
        }
        let first = Task { await rounds.run(work) }
        await gate.arrivals(1)
        await withTaskGroup { group in
            for _ in 0 ..< 50 { group.addTask { await rounds.run(work) } }
            for _ in 0 ..< 200 { await Task.yield() }
            await gate.open()
        }
        await first.value
        #expect(begun.value < 50)
        #expect(begun.value >= 2)
    }

    @Test func aCallReturnsOnlyAfterARoundThatSawItsChange() async {
        let rounds = Rounds()
        let changes = Tally(), seen = Tally(), running = Tally(), late = Tally()
        await withTaskGroup { group in
            for _ in 0 ..< 200 {
                group.addTask {
                    let mine = changes.add()
                    await rounds.run {
                        #expect(running.add() == 1)
                        let now = changes.value
                        await Task.yield()
                        seen.raise(to: now)
                        running.add(-1)
                    }
                    if seen.value < mine { late.add() }
                }
            }
        }
        #expect(late.value == 0)
    }
}
