import PotooInterface

extension EngineRegistry {
    /// The builds sessions are running now, by request, across every registered engine.
    func buildsInUse() async -> Set<BuildRequestID> {
        var inUse: Set<BuildRequestID> = []
        for engine in all {
            for running in await engine.runtime.runningSessions() {
                inUse.insert(running.evidence.buildRequest)
            }
        }
        return inUse
    }
}
