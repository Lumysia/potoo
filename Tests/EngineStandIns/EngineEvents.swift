import PotooInterface

extension EngineEvent {
    package var outcome: SessionOutcome? {
        guard case .ended(let outcome, _) = self else { return nil }
        return outcome
    }

    package var isPlayable: Bool {
        guard case .playable = self else { return false }
        return true
    }

    package var commit: SaveCommit? {
        guard case .saveCommitted(let commit) = self else { return nil }
        return commit
    }
}

extension [EngineEvent] {
    package var commits: [SaveCommit] { compactMap(\.commit) }
    package var isPlayable: Bool { contains(where: \.isPlayable) }
    package var outcome: SessionOutcome? { last?.outcome }
}
