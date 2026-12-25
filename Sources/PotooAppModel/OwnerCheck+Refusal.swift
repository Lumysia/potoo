import PotooInterface

extension OwnerCheck {
    nonisolated(nonsending) func passes(for purpose: String, refused: (Reason) -> Void) async -> Bool {
        let answer = await outcome { () async throws(Reason) in try await self.confirm(for: purpose) }
        guard case .failure(let reason) = answer else { return true }
        if reason != .cancelled { refused(reason) }
        return false
    }
}
