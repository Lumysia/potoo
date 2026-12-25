import PotooInterface

extension [EngineEvent] {
    package var commits: [SaveCommit] {
        compactMap { if case .saveCommitted(let commit) = $0 { commit } else { nil } }
    }

    package var isPlayable: Bool {
        contains { if case .playable = $0 { true } else { false } }
    }

    package var outcome: SessionOutcome? {
        guard case .ended(let outcome, _)? = last else { return nil }
        return outcome
    }
}
