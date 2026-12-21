import enum BurrowCore.BurrowError
import struct BurrowCore.FriendCode
import protocol BurrowCore.Friends
import struct BurrowCore.Introduction

extension Friends {
    /// Finds whoever a friend code typed or scanned names; text that is no code is invalid.
    func lookUp(typed text: String) async throws(BurrowError) -> Introduction {
        guard let code = FriendCode(text) else { throw .invalid }
        return try await lookUp(code: code)
    }
}
