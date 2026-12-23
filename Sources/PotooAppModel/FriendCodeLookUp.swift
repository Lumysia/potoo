import BurrowCore

extension Friends {
    func lookUp(typed text: String) async throws(BurrowError) -> Introduction {
        guard let code = FriendCode(text) else { throw .invalid }
        return try await lookUp(code: code)
    }
}
