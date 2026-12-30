import BurrowCore
import Foundation
import Observation

public struct FoundMessage: Identifiable, Hashable, Sendable {
    public let scope: Scope
    public let message: Message

    public init(scope: Scope, message: Message) {
        self.scope = scope
        self.message = message
    }

    public var id: MessageID { message.id }
}

@Observable
public final class MessageSearch: BurrowActing {
    public private(set) var found: [FoundMessage] = []
    /// What `found` answers, which is behind what is being typed until the search is through.
    public private(set) var query = SearchQuery("")
    public var failure: BurrowError?

    private static let pause: Duration = .milliseconds(200)

    private let burrow: Burrow
    private let scopes: () -> [Scope]

    public init(burrow: Burrow, in scopes: @escaping () -> [Scope]) {
        self.burrow = burrow
        self.scopes = scopes
    }

    public func find(_ typed: String) async {
        let query = SearchQuery(typed)
        guard query != self.query else { return }
        guard !query.isEmpty else {
            found = []
            self.query = query
            return
        }
        guard (try? await Task.sleep(for: Self.pause)) != nil else { return }
        var found: [FoundMessage] = []
        for scope in scopes() {
            let messages = await perform { () async throws(BurrowError) in try await self.burrow.conversations.search(query.text, in: scope) }
            guard let messages, !Task.isCancelled else { return }
            found += messages.map { FoundMessage(scope: scope, message: $0) }
        }
        self.found = found.sorted { $0.message.sentAt > $1.message.sentAt }
        self.query = query
    }
}
