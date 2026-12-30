import BurrowCore
import Observation
import PotooBurrow

@Observable
final class EarlierPosts: BurrowActing {
    var failure: BurrowError?
    private let identity: IdentityModel
    private let hosts: BuildHostPeople
    private var arrivedNotes = 0
    /// The posts passed over because their note is still on its way, nil while they are being read.
    @ObservationIgnored private var awaiting: Set<MomentID>?

    init(identity: IdentityModel, hosts: BuildHostPeople) {
        self.identity = identity
        self.hosts = hosts
    }

    func follow() async {
        let notes = Task { await followNotes() }
        defer { notes.cancel() }
        for await _ in Observations({ self.state }) {
            await share()
        }
    }

    /// The feed tells only of the pages it has loaded, so a note for an older post is heard of here.
    private func followNotes() async {
        var following: Task<Void, Never>?
        for await burrow in Observations({ self.identity.burrow }) {
            following?.cancel()
            following = burrow.map { burrow in
                let events = burrow.events()
                return Task {
                    for await event in events {
                        if case .momentChanged(let post) = event, awaiting?.contains(post) != false { arrivedNotes += 1 }
                    }
                }
            }
        }
        following?.cancel()
    }

    private struct State: Equatable {
        let burrow: ObjectIdentifier
        let readers: Set<PersonID>
        let mine: Set<MomentID>
        let arrivedNotes: Int
    }

    private var state: State? {
        identity.burrow.map { burrow in
            State(
                burrow: ObjectIdentifier(burrow),
                readers: hosts.friends(in: burrow),
                mine: Set(burrow.moments.feed.moments.filter { $0.author == burrow.identity.me && !$0.awaitsAuthorNote }.map(\.id)),
                arrivedNotes: arrivedNotes
            )
        }
    }

    private func share() async {
        guard let burrow = identity.burrow else { return }
        awaiting = nil
        let posts = await perform { () async throws(BurrowError) in try await burrow.moments.posts(by: burrow.identity.me) } ?? []
        awaiting = Set(posts.filter(\.awaitsAuthorNote).map(\.id))
        for post in posts {
            guard case .friends(let readers)? = post.audience else { continue }
            for friend in hosts.friends(in: burrow).subtracting(readers) where post.isMeant(for: friend) {
                await perform { () async throws(BurrowError) in try await burrow.moments.share(post.id, with: [friend]) }
            }
        }
    }
}
