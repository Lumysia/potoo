import PotooSystem
import Synchronization
import Testing

struct AgentStartTests {
    /// Gives back the old job when it is registered while that job is still there, as launchd does.
    private final class Agent: BackgroundAgent {
        struct State {
            var holdsJob = false, isStale = false, leavesByItself = true, startsNever = false
            var registrations = 0, drops = 0
        }

        let state: Mutex<State>
        let needsApproval: Bool

        init(_ state: State = State(), needsApproval: Bool = false) {
            self.state = Mutex(state)
            self.needsApproval = needsApproval
        }

        func register() {
            state.withLock {
                $0.isStale = $0.holdsJob && $0.isStale
                $0.holdsJob = true
                $0.registrations += 1
            }
        }

        func unregister() async { state.withLock { if $0.leavesByItself { $0.holdsJob = false } } }
        func holdsJob() async -> Bool { state.withLock(\.holdsJob) }
        func dropJob() async { state.withLock { $0.holdsJob = false; $0.drops += 1 } }
        func isRunning() async -> Bool { state.withLock { $0.holdsJob && !$0.isStale && !$0.startsNever } }
    }

    private func start(_ agent: Agent) async throws -> Bool {
        try await AgentStart(agent, leaving: .milliseconds(20), starting: .milliseconds(20), step: .milliseconds(1)).start()
    }

    @Test func aFirstRegistrationRuns() async throws {
        let agent = Agent()
        #expect(try await start(agent))
        #expect(agent.state.withLock(\.registrations) == 1 && agent.state.withLock(\.drops) == 0)
    }

    @Test func aJobTheSystemKeepsIsDroppedBeforeTheNextRegistration() async throws {
        let agent = Agent(.init(holdsJob: true, isStale: true, leavesByItself: false))
        #expect(try await start(agent))
        #expect(agent.state.withLock(\.registrations) == 1 && agent.state.withLock(\.drops) == 1)
    }

    @Test func anAgentThatNeverStartsIsTriedTwiceAndReported() async throws {
        let agent = Agent(.init(startsNever: true))
        #expect(try await !start(agent))
        #expect(agent.state.withLock(\.registrations) == 2)
    }

    @Test func anAgentThatWaitsForThePersonIsNotTriedAgain() async throws {
        let agent = Agent(.init(startsNever: true), needsApproval: true)
        #expect(try await start(agent))
        #expect(agent.state.withLock(\.registrations) == 1)
    }

    @Test func aStartThatIsStoppedRegistersNothingMore() async throws {
        let agent = Agent(.init(startsNever: true))
        let starting = Task { try await AgentStart(agent, starting: .seconds(60), step: .milliseconds(1)).start() }
        while agent.state.withLock(\.registrations) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        starting.cancel()
        _ = await starting.result
        #expect(agent.state.withLock(\.registrations) == 1)
    }

    @Test func aJobTheSystemKeepsAfterTheEndIsRemoved() async {
        let agent = Agent(.init(holdsJob: true, leavesByItself: false))
        await AgentStart(agent, leaving: .milliseconds(20), step: .milliseconds(1)).clearJob()
        #expect(agent.state.withLock { !$0.holdsJob && $0.drops == 1 })
    }
}
