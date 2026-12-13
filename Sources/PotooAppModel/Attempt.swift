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

func outcome<T, Failure: Error>(_ action: () async throws(Failure) -> T) async -> Result<T, Failure> {
    do throws(Failure) {
        return .success(try await action())
    } catch {
        return .failure(error)
    }
}
