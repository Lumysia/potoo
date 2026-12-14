import BurrowCore

extension ConversationView {
    /// Every message the conversation keeps, loading older pages until none are left.
    public func everything() async -> [Message] {
        while hasOlder {
            guard (try? await loadOlder()) != nil else { break }
        }
        return messages
    }
}
