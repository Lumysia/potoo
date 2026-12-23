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
    public private(set) var items: [LibraryItem] = []
    public var failure: BurrowError?
    public var problem: Reason?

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

    public var thisMacEntry: HostEntry? { entries.first(where: \.isThisMac) }

    public var sources: [BuildSource] {
        let entries = entries
        let own = entries.filter(\.isThisMac).map { source($0.host, kind: .thisMac($0)) }
        let used = entries.filter { !$0.isThisMac && person($0.id)?.relation == .friend }.map { source($0.host, kind: .host($0)) }
        let listed = Set(entries.map(\.id))
        let asked = waiting.map { BuildSource(id: PotooInterface.PersonID($0.id.description), name: $0.displayName, kind: .asked, games: []) }.filter { !listed.contains($0.id) }
        let copied = folders.compactMap { folder -> BuildSource? in
            guard case .buildFolder(let name, let bytes) = folder.origin else { return nil }
            return source(folder, kind: .folder(name: name, bytes: bytes))
        }
        return own + [used, asked, copied].flatMap { $0.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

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

    /// Keeps the hosts and the games that come from them current alone, for a page about one of them.
    public func followHosts() async {
        let hostChanges = services.buildClient.changes()
        let libraryChanges = services.library.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in hostChanges { await self.reload() } }
            group.addTask { for await _ in libraryChanges { await self.reload() } }
        }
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

    /// What removing `source` would do to its games: each one another source offers at its
    /// version or newer, with all its add-ons, can move to the first such source that is online.
    public func removal(of source: BuildSource) async -> SourceRemoval {
        let usable = Set(sources.filter { $0.kind != .asked && $0.id != source.id }.map(\.id))
        let hosts = await services.buildClient.hosts().filter { usable.contains($0.id) }
        var moves: [PlayChoice] = []
        for game in source.games {
            let choice = items.first { $0.entry.title == game.title }?.choice
            let offers = await InstallOptionsModel.sources(of: game.title, offering: choice, among: hosts, in: services.buildClient).filter { $0.blocker == nil }
            if let offer = offers.first(where: { $0.host.status != nil }) ?? offers.first {
                moves.append(offer.plan.choice())
            }
        }
        return SourceRemoval(source: source, moves: moves)
    }

    /// Removes a source, first moving the games that can move when `moving`. A host stops building
    /// for this person and its chat leaves the lists, a request is withdrawn, a build folder's files
    /// are deleted, and this Mac's own host is turned off. Games that stay keep playing.
    public func remove(_ removal: SourceRemoval, moving: Bool) async {
        if moving {
            for choice in removal.moves {
                problem = await attempt { try await self.services.library.choose(choice) }
                if problem != nil { return }
            }
        }
        switch removal.source.kind {
        case .host, .asked:
            await unfriend(removal.source.id)
        case .folder:
            problem = await attempt { try await self.services.buildClient.removeBuildFolder(removal.source.id) }
        case .thisMac:
            await thisMac?.turnOff()
        }
        await reload()
    }

    /// The host as a friend in Burrow, with the name it gives itself and the one this person gave it.
    public func person(_ host: PotooInterface.PersonID) -> Person? {
        burrowPerson(host).flatMap { burrow.friends.directory.person($0) }
    }

    private func standing(of introduction: Introduction) -> Standing {
        guard HostProfile.isHost(introduction.profile) else { return .notAHost }
        switch burrow.friends.directory.person(introduction.person)?.relation {
        case .friend: return .added
        case .requestSent: return .asked
        default: return .new
        }
    }

    private func unfriend(_ host: PotooInterface.PersonID) async {
        guard let person = burrowPerson(host) else { return }
        guard await perform({ () async throws(BurrowError) in try await self.burrow.friends.remove(person) }) != nil else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.conversations.hide(.pair(person)) }
    }

    private func source(_ host: BuildHost, kind: BuildSource.Kind) -> BuildSource {
        let games = items.filter { ($0.choice?.host ?? $0.entry.host) == host.id }.map(\.entry)
        return BuildSource(id: host.id, name: host.name, kind: kind, games: games.sorted { $0.name.resolved().localizedStandardCompare($1.name.resolved()) == .orderedAscending })
    }

    private func burrowPerson(_ host: PotooInterface.PersonID) -> BurrowCore.PersonID? {
        BurrowCore.PersonID(host.rawValue)
    }

    private func reload() async {
        let all = await services.buildClient.hosts()
        hosts = all.filter { $0.origin == .person }
        folders = all.filter { if case .buildFolder = $0.origin { true } else { false } }
        switch await outcome({ () async throws(Reason) in try await self.services.library.items() }) {
        case .success(let read): items = read
        case .failure(let reason): problem = reason
        }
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
