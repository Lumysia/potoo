import Synchronization

/// Something that can be registered under a unique key.
public protocol Registrable: Sendable {
    associatedtype Key: Hashable & Sendable
    var key: Key { get }
}

/// The one registration mechanism behind every extension point: engines, data kinds,
/// workshop kinds, achievement rule sources, and the interface's cards and editors.
///
/// Adding a thing is registering it; nothing else in the app changes. Registration usually
/// happens at startup, reads happen anywhere, and `changes()` tells readers when the set moved.
public final class Registry<Entry: Registrable>: Sendable {
    private struct State {
        var order: [Entry.Key] = []
        var entries: [Entry.Key: Entry] = [:]
    }

    private let state = Mutex(State())
    private let hub = EventHub<Entry.Key>()

    public init() {}

    /// A registry holding `entries`; two entries with one key are refused.
    public convenience init(_ entries: [Entry]) throws(Reason) {
        self.init()
        for entry in entries {
            try register(entry)
        }
    }

    /// Adds an entry; a second entry with the same key is refused.
    public func register(_ entry: Entry) throws(Reason) {
        let added = state.withLock { state in
            guard state.entries[entry.key] == nil else { return false }
            state.order.append(entry.key)
            state.entries[entry.key] = entry
            return true
        }
        guard added else { throw Reason.alreadyRegistered.with(["key": String(describing: entry.key)]) }
        hub.send(entry.key)
    }

    /// Adds or replaces an entry, for registrants that re-register (a game update brings new settings).
    public func upsert(_ entry: Entry) {
        state.withLock { state in
            if state.entries.updateValue(entry, forKey: entry.key) == nil {
                state.order.append(entry.key)
            }
        }
        hub.send(entry.key)
    }

    public func remove(_ key: Entry.Key) {
        let removed = state.withLock { state in
            guard state.entries.removeValue(forKey: key) != nil else { return false }
            state.order.removeAll { $0 == key }
            return true
        }
        if removed { hub.send(key) }
    }

    public subscript(key: Entry.Key) -> Entry? {
        state.withLock { $0.entries[key] }
    }

    /// Every entry, in registration order.
    public var all: [Entry] {
        state.withLock { state in state.order.compactMap { state.entries[$0] } }
    }

    /// The key of each entry added, replaced or removed.
    public func changes() -> AsyncStream<Entry.Key> {
        hub.subscribe()
    }
}
