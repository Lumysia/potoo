import BurrowCore

extension ConversationView {
    /// Every message the conversation keeps, loading older pages until none are left. While
    /// another reader's page is on its way, this one lets it land instead of asking again.
    public func everything() async -> [Message] {
        while hasOlder {
            if isLoadingOlder {
                await Task.yield()
            } else if (try? await loadOlder()) == nil {
                break
            }
        }
        return messages
    }
}
