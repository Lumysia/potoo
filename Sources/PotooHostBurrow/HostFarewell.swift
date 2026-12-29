import BurrowCore

/// Ends a host's friendships, so it leaves the lists of the people who used it.
public struct HostFarewell: Sendable {
    private let burrow: Burrow

    public init(burrow: Burrow) {
        self.burrow = burrow
    }

    public func say() async -> Int {
        let (friends, requests) = await MainActor.run { [burrow] in
            (burrow.friends.directory.friends.map(\.id), burrow.friends.directory.requests.map(\.id))
        }
        var told = 0
        for person in friends where (try? await burrow.friends.remove(person)) != nil { told += 1 }
        for person in requests where (try? await burrow.friends.decline(person)) != nil { told += 1 }
        return told
    }
}
