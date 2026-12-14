import PotooInterface

nonisolated private let calls = Log("calls")

nonisolated(nonsending) func attempt(fileID: String = #fileID, function: String = #function, _ action: () async throws -> Void) async -> Reason? {
    let start = ContinuousClock.now
    do {
        try await action()
        logged(fileID, function, start, failure: nil)
        return nil
    } catch {
        let reason = Reason(error)
        logged(fileID, function, start, failure: reason == .cancelled ? nil : "\(reason)")
        return reason == .cancelled ? nil : reason
    }
}

nonisolated(nonsending) func outcome<T, Failure: Error>(fileID: String = #fileID, function: String = #function, _ action: () async throws(Failure) -> T) async -> Result<T, Failure> {
    let start = ContinuousClock.now
    do throws(Failure) {
        let value = try await action()
        logged(fileID, function, start, failure: nil)
        return .success(value)
    } catch {
        logged(fileID, function, start, failure: "\(error)")
        return .failure(error)
    }
}

nonisolated private func logged(_ fileID: String, _ function: String, _ start: ContinuousClock.Instant, failure: String?) {
    let caller = fileID.split(separator: "/").last.map { $0.replacing(".swift", with: "") } ?? fileID[...]
    let ms = (ContinuousClock.now - start).milliseconds
    if let failure {
        calls.problem("\(caller).\(function) failed: \(failure) in \(ms) ms")
    } else {
        calls.note("\(caller).\(function) ok in \(ms) ms")
    }
}
