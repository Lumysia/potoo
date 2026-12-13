struct SerialChains<Key: Hashable> {
    struct Entry {
        let previous: Task<Void, Never>?
        let mine: Task<Void, Never>
        let end: AsyncStream<Void>.Continuation
    }

    private var tails: [Key: Task<Void, Never>] = [:]

    mutating func enter(_ key: Key) -> Entry {
        let (ended, end) = AsyncStream<Void>.makeStream()
        let mine = Task { for await _ in ended {} }
        defer { tails[key] = mine }
        return Entry(previous: tails[key], mine: mine, end: end)
    }

    mutating func leave(_ key: Key, _ entry: Entry) {
        entry.end.finish()
        if tails[key] == entry.mine { tails[key] = nil }
    }
}
