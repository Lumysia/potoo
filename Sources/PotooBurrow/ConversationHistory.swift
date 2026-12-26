import BurrowCore

extension ConversationView {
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
