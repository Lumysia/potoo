import BurrowCore
import Observation
import PotooBurrow

final class EarlierPosts: BurrowActing {
    var failure: BurrowError?
    private let identity: IdentityModel
    private let hosts: BuildHostPeople

    init(identity: IdentityModel, hosts: BuildHostPeople) {
        self.identity = identity
        self.hosts = hosts
    }

    func follow() async {
        for await _ in Observations({ self.state }) {
            await share()
        }
    }

    private struct State: Equatable {
        let burrow: ObjectIdentifier
        let readers: Set<PersonID>
        let mine: Set<MomentID>
    }

    private var state: State? {
        identity.burrow.map { burrow in
            State(
                burrow: ObjectIdentifier(burrow),
                readers: hosts.friends(in: burrow),
                mine: Set(burrow.moments.feed.moments.filter { $0.author == burrow.identity.me && !$0.awaitsAuthorNote }.map(\.id))
            )
        }
    }

    private func share() async {
        guard let burrow = identity.burrow else { return }
        let posts = await perform { () async throws(BurrowError) in try await burrow.moments.posts(by: burrow.identity.me) } ?? []
        for post in posts {
            guard case .friends(let readers)? = post.audience else { continue }
            for friend in hosts.friends(in: burrow).subtracting(readers) where post.isMeant(for: friend) {
                await perform { () async throws(BurrowError) in try await burrow.moments.share(post.id, with: [friend]) }
            }
        }
    }
}
