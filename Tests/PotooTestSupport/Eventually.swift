/// For state that nothing announces; a test that can await an event does that instead. Throws
/// instead of recording an issue because a target outside the test bundles can't import `Testing`.
nonisolated(nonsending) public func eventually(
    within limit: Duration = .seconds(30), file: String = #fileID, line: Int = #line, _ condition: () async throws -> Bool
) async throws {
    let deadline = ContinuousClock.now + limit
    while try await !condition() {
        guard ContinuousClock.now < deadline else { throw NeverHeld(place: "\(file):\(line)", limit: limit) }
        try await Task.sleep(for: .milliseconds(5))
    }
}

public struct NeverHeld: Error, CustomStringConvertible {
    public let place: String
    public let limit: Duration

    public var description: String { "the condition at \(place) didn't hold within \(limit)" }
}
