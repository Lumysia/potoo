import PotooInterface

struct Preparing {
    let request: BuildRequestID
    let task: Task<Void, Never>
}

extension GameInstaller {
    /// The requests whose answers or chunks the installer still waits for.
    public func requestsUnderWay() async -> Set<BuildRequestID> {
        Set(preparations.values.map(\.request)).union(withdrawn.values).union(joins.keys).union(await chunks.errands.map(\.request))
    }

    /// Stops what the leaving player's Burrow was needed for; `resume` picks it up again.
    public func pause(except staying: Set<BuildRequestID>) async {
        let repairing = Set(await chunks.errands.filter { staying.contains($0.request) && $0.kind == .restore }.map(\.title))
        let preparing = preparations.filter { !staying.contains($0.value.request) }
        let restoring = restores.filter { !repairing.contains($0.key) }
        let rollingBack = rollbacks.filter { !repairing.contains($0.key) }
        let joining = joins.filter { !staying.contains($0.key) }
        for title in preparing.keys { preparations[title] = nil }
        for title in restoring.keys { restores[title] = nil }
        for title in rollingBack.keys { rollbacks[title] = nil }
        let stopped = preparing.values.map(\.task) + restoring.values + rollingBack.values + joining.values
        for task in stopped { task.cancel() }
        await chunks.stop(except: staying)
        for task in stopped { await task.value }
    }

    public func resume() async {
        guard folderOpen else { return }
        for title in await knownTitles() where preparations[title] == nil {
            await settle(title)
        }
        await joinArchives()
        reportHeld()
    }
}
