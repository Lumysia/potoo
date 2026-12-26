import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@MainActor
@Observable
public final class BuildHostPeople {
    public private(set) var ids: Set<PersonID> = []
    @ObservationIgnored private var following: Task<Void, Never>?

    public init(builds: any BuildServiceClient) {
        following = Task { [weak self] in
            let changes = builds.changes()
            await self?.reload(from: builds)
            for await change in changes where change == .hosts {
                await self?.reload(from: builds)
            }
        }
    }

    public func contains(_ person: Person) -> Bool {
        ids.contains(person.id) || HostProfile.isHost(person.profile)
    }

    public func contains(_ scope: Scope) -> Bool {
        if case .pair(let person) = scope { ids.contains(person) } else { false }
    }

    public func friends(in burrow: Burrow) -> Set<PersonID> {
        Set(burrow.friends.directory.friends.filter { !contains($0) }.map(\.id))
    }

    private func reload(from builds: any BuildServiceClient) async {
        let hosts = await builds.hosts().filter { $0.origin == .person }
        ids = Set(hosts.compactMap { PersonID($0.id) })
    }
}
