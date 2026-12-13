import PotooInterface

func attempt(_ action: () async throws -> Void) async -> Reason? {
    do {
        try await action()
        return nil
    } catch {
        let reason = Reason(error)
        return reason == .cancelled ? nil : reason
    }
}
