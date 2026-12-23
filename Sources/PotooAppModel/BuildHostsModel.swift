import Foundation
import Observation
import PotooBurrow
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.Introduction
import struct BurrowCore.Person
import typealias BurrowCore.PersonID

/// A build host as the list shows it: what the app hears from it, and whether it is the host
/// running on this Mac.
public struct HostEntry: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case working(running: Int, waiting: Int)
        /// A game plays on the host's machine, and what is asked of the host waits for it to end.
        case paused(waiting: Int)
        case ready
        /// This Mac's own host is on, but no status from it has arrived yet.
        case connecting
        case offline
    }

    public var host: BuildHost
    public var state: State
    public var isThisMac: Bool

    public var id: PotooInterface.PersonID { host.id }

    /// `thisMac` is the state of the host this Mac runs, when it can run one: the row of that host
    /// never says offline while it is on, since the app only waits for its first word.
    public init(host: BuildHost, thisMac: ThisMacHostState?) {
        self.host = host
        var isThisMac = false
        var isOn = false
        switch thisMac {
        case .on(let card):
            isOn = true
            isThisMac = card?.person == host.id.rawValue
        case .needsApproval, .off, nil:
            break
        }
        self.isThisMac = isThisMac
        if let status = host.status {
            state = if status.paused != nil {
                .paused(waiting: status.queued)
            } else if status.jobs.isEmpty && status.queued == 0 {
                .ready
            } else {
                .working(running: status.jobs.count, waiting: status.queued)
            }
        } else {
            state = isThisMac && isOn ? .connecting : .offline
        }
    }
}

/// The page where the build hosts a person uses are added, renamed and removed, and where a Mac
/// that can run a host of its own turns it on.
@Observable
public final class BuildHostsModel {
    /// Where a host found by its friend code stands with this person.
    public enum Standing: Hashable, Sendable {
        case new
        /// A request to the host is already waiting for its owner.
        case asked
        case added
        /// The code belongs to someone who is not a build host.
        case notAHost
    }

    public struct Found: Hashable, Sendable {
        public let introduction: Introduction
        public let standing: Standing

        public var name: String { introduction.profile.name }
    }

    public let burrow: Burrow
    /// This Mac's own build host, where the owner answers people who ask to use it.
    public let thisMac: ThisMacHostModel?
    /// The people who build for this device; exported build folders are a way to install, not a host.
    public private(set) var hosts: [BuildHost] = []
    /// Builds copied onto this device as folders, each a host of what it holds.
    public private(set) var folders: [BuildHost] = []
    public var failure: BurrowError?
    /// Why a build folder couldn't be removed.
    public var folderFailure: Reason?

    private let services: AppServices

    public init(burrow: Burrow, services: AppServices) {
        self.burrow = burrow
        self.services = services
        thisMac = services.thisMac.map { ThisMacHostModel(host: $0) }
    }

    public var entries: [HostEntry] {
        let local = thisMac?.state
        return hosts.map { HostEntry(host: $0, thisMac: local) }
    }

    /// The hosts of other people that build for this person, which the page lets them rename and remove.
    public var used: [HostEntry] {
        entries.filter { !$0.isThisMac && person($0.id)?.relation == .friend }
    }

    public var thisMacEntry: HostEntry? { entries.first(where: \.isThisMac) }

    /// Hosts this person asked to use that their owners have not allowed yet.
    public var waiting: [Person] {
        burrow.friends.directory.sentRequests.filter { HostProfile.isHost($0.profile) }
    }

    /// Keeps the page current while it is shown: the hosts, and this Mac's own host where there is one.
    public func follow() async {
        await withTaskGroup { group in
            group.addTask { await self.followHosts() }
            group.addTask { await self.thisMac?.follow() }
        }
    }

    /// Keeps the hosts current alone, for a page about one of them.
    public func followHosts() async {
        let changes = services.buildClient.changes()
        await reload()
        for await _ in changes { await reload() }
    }

    public func lookUp(code text: String) async -> Found? {
        guard let introduction = await perform({ () async throws(BurrowError) in try await self.burrow.friends.lookUp(typed: text) }) else { return nil }
        return Found(introduction: introduction, standing: standing(of: introduction))
    }

    /// Asks the host's owner to allow this person and says where the host stands now; the host shows
    /// up once they allow it. Nothing is sent, and nil comes back, for a host that isn't new.
    public func send(_ found: Found) async -> Found? {
        guard found.standing == .new,
              await perform({ () async throws(BurrowError) in try await self.burrow.friends.sendRequest(to: found.introduction) }) != nil
        else { return nil }
        return Found(introduction: found.introduction, standing: standing(of: found.introduction))
    }

    /// Gives the host a name on this person's devices; an empty name goes back to the one the host gives itself.
    public func rename(_ host: PotooInterface.PersonID, to name: String) async {
        guard let person = person(host) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nickname = name.isEmpty || name == person.profile.name ? nil : name
        guard nickname != person.nickname else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.friends.setNickname(nickname, for: person.id) }
    }

    /// Stops the host building for this person: they stop being its friend, and its chat leaves the lists.
    public func remove(_ host: PotooInterface.PersonID) async {
        guard let person = burrowPerson(host) else { return }
        guard await perform({ () async throws(BurrowError) in try await self.burrow.friends.remove(person) }) != nil else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.conversations.hide(.pair(person)) }
        await reload()
    }

    /// The host as a friend in Burrow, with the name it gives itself and the one this person gave it.
    public func person(_ host: PotooInterface.PersonID) -> Person? {
        burrowPerson(host).flatMap { burrow.friends.directory.person($0) }
    }

    /// Deletes a build folder from this device. Games got from it stay installed; another host
    /// that has the same game can become their source.
    public func removeFolder(_ host: PotooInterface.PersonID) async {
        folderFailure = await attempt { try await self.services.buildClient.removeBuildFolder(host) }
        await reload()
    }

    private func standing(of introduction: Introduction) -> Standing {
        guard HostProfile.isHost(introduction.profile) else { return .notAHost }
        switch burrow.friends.directory.person(introduction.person)?.relation {
        case .friend: return .added
        case .requestSent: return .asked
        default: return .new
        }
    }

    private func burrowPerson(_ host: PotooInterface.PersonID) -> BurrowCore.PersonID? {
        BurrowCore.PersonID(host.rawValue)
    }

    private func reload() async {
        let all = await services.buildClient.hosts()
        hosts = all.filter { $0.origin == .person }
        folders = all.filter { if case .buildFolder = $0.origin { true } else { false } }
    }

    @discardableResult
    private func perform<T>(function: String = #function, _ action: () async throws(BurrowError) -> T) async -> T? {
        switch await outcome(function: function, action) {
        case .success(let value): return value
        case .failure(let error):
            failure = error
            return nil
        }
    }
}
