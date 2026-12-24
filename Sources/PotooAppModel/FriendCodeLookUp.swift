import BurrowCore
import Foundation

extension FriendCode {
    public init?(shared text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), url.scheme != nil {
            guard let code = (try? AppRoute(url: url))?.friendCode else { return nil }
            self = code
        } else {
            guard let code = FriendCode(text) else { return nil }
            self = code
        }
    }
}

extension Friends {
    func lookUp(typed text: String) async throws(BurrowError) -> Introduction {
        guard let code = FriendCode(shared: text) else { throw .invalid }
        return try await lookUp(code: code)
    }
}
