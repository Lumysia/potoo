import Foundation
import Observation
import PotooInterface
import struct BurrowCore.Person
import typealias BurrowCore.PersonID
import PotooBurrow
import enum BurrowCore.Scope

/// The people in Burrow who are build hosts: those the build client hears from, and those whose
/// profile says so, which is known before a host has sent anything. A host is someone's machine,
/// not someone to talk to: it has its place under Build Hosts and is left out of friends, chats
/// and what waits unread.
@MainActor
@Observable
public final class BuildHostPeople {
    public private(set) var ids: Set<BurrowCore.PersonID> = []
    @ObservationIgnored private var following: Task<Void, Never>?

    public init(builds: any BuildServiceClient) {
        following = Task { [weak self] in
            await self?.reload(from: builds)
            for await change in builds.changes() where change == .hosts {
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

    private func reload(from builds: any BuildServiceClient) async {
        let hosts = await builds.hosts().filter { $0.origin == .person }
        ids = Set(hosts.compactMap { BurrowCore.PersonID($0.id.rawValue) })
    }
}
