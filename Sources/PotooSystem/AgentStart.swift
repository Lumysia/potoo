import Foundation

/// A program the system starts in the background and starts again when it ends.
public protocol BackgroundAgent: Sendable {
    func register() throws
    func unregister() async throws
    /// Whether the system waits for the person to allow it.
    var needsApproval: Bool { get }
    /// Whether the system still has the job of a registration.
    func holdsJob() async -> Bool
    func dropJob() async
    func isRunning() async -> Bool
}

/// Registers an agent so that it really runs. In a copy signed without a team the system ties a job
/// to one exact build of its program, and registering before the job of the last one is gone gives
/// back that job, which then never starts while it is still listed as on.
public struct AgentStart: Sendable {
    private let agent: any BackgroundAgent
    private let leaving: Duration
    private let starting: Duration
    private let step: Duration

    public init(_ agent: any BackgroundAgent, leaving: Duration = .seconds(10), starting: Duration = .seconds(15), step: Duration = .milliseconds(200)) {
        self.agent = agent
        self.leaving = leaving
        self.starting = starting
        self.step = step
    }

    /// Returns whether the agent runs, or waits only for the person to allow it. Cancelled, it
    /// registers nothing more.
    public func start() async throws -> Bool {
        for _ in 0..<2 {
            try? await agent.unregister()
            await clearJob()
            try Task.checkCancellation()
            try agent.register()
            if agent.needsApproval { return true }
            if await isUp() { return true }
        }
        return false
    }

    /// Waits until the system has no job left of an agent that was unregistered, and removes one it
    /// keeps.
    public func clearJob() async {
        guard await !comes(within: leaving, { await !agent.holdsJob() }) else { return }
        await agent.dropJob()
        _ = await comes(within: leaving) { await !agent.holdsJob() }
    }

    public func isUp() async -> Bool {
        await comes(within: starting) { await agent.isRunning() }
    }

    private func comes(within limit: Duration, _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while await !condition() {
            guard ContinuousClock.now < deadline, (try? await Task.sleep(for: step)) != nil else { return false }
        }
        return true
    }
}
