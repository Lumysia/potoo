import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

public struct HostEntry: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case working(running: Int, waiting: Int)
        case paused(waiting: Int)
        case ready
        case connecting
        case offline
    }

    public var host: BuildHost
    public var state: State
    public var isThisMac: Bool

    public var id: PersonRef { host.id }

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

@Observable
public final class BuildHostsModel: BurrowActing {
    public enum Standing: Hashable, Sendable {
        case new
        case asked
        case added
        case notAHost
    }

    public struct Found: Hashable, Sendable {
        public let introduction: Introduction
        public let standing: Standing

        public var name: String { introduction.profile.name }
    }

    public let burrow: Burrow
    public let thisMac: ThisMacHostModel?
    public private(set) var hosts: [BuildHost] = []
    public private(set) var folders: [BuildHost] = []
    public private(set) var items: [LibraryItem] = []
    private var engines: [PersonRef: [EngineOffer]] = [:]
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
        let asked = waiting.map { BuildSource(id: PersonRef($0.id), name: $0.displayName, kind: .asked, games: []) }.filter { !listed.contains($0.id) }
        let copied = folders.compactMap { folder -> BuildSource? in
            guard case .buildFolder(let name, let bytes) = folder.origin else { return nil }
            return source(folder, kind: .folder(name: name, bytes: bytes))
        }
        return own + [used, asked, copied].flatMap { $0.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    public var waiting: [Person] {
        burrow.friends.directory.sentRequests.filter { HostProfile.isHost($0.profile) }
    }

    public func follow() async {
        await withTaskGroup { group in
            group.addTask { await self.followHosts() }
            group.addTask { await self.thisMac?.follow() }
        }
    }

    public func followHosts() async {
        let hostChanges = services.buildClient.changes()
        let libraryChanges = services.library.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask { for await _ in hostChanges { await self.reload() } }
            group.addTask { for await _ in libraryChanges { await self.reload() } }
        }
    }

    public func codeFinder() -> CodeFinder<Found> {
        CodeFinder { [self] text in
            await outcome { () async throws(BurrowError) in try await burrow.friends.lookUp(typed: text) }
                .map { Found(introduction: $0, standing: standing(of: $0)) }
        } fail: { [weak self] in self?.failure = $0 }
    }

    public func send(_ found: Found) async -> Found? {
        guard found.standing == .new,
              await perform({ () async throws(BurrowError) in try await self.burrow.friends.sendRequest(to: found.introduction) }) != nil
        else { return nil }
        return Found(introduction: found.introduction, standing: standing(of: found.introduction))
    }

    public func rename(_ host: PersonRef, to name: String) async {
        guard let person = person(host) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nickname = name.isEmpty || name == person.profile.name ? nil : name
        guard nickname != person.nickname else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.friends.setNickname(nickname, for: person.id) }
    }

    public func removal(of source: BuildSource) async -> SourceRemoval {
        let usable = Set(sources.filter { $0.kind != .asked && $0.id != source.id }.map(\.id))
        let hosts = await services.buildClient.hosts().filter { usable.contains($0.id) }
        var moves: [PlayChoice] = []
        for game in source.games {
            let choice = items.first { $0.entry.title == game.title }?.choice
            let offers = await InstallOptionsModel.sources(of: game.title, offering: choice, among: hosts, services: services).filter { $0.blocker == nil }
            if let offer = offers.first(where: { $0.host.status != nil }) ?? offers.first {
                moves.append(offer.plan.choice())
            }
        }
        return SourceRemoval(source: source, moves: moves)
    }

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

    public func person(_ host: PersonRef) -> Person? {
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

    private func unfriend(_ host: PersonRef) async {
        guard let person = burrowPerson(host) else { return }
        guard await perform({ () async throws(BurrowError) in try await self.burrow.friends.remove(person) }) != nil else { return }
        await perform { () async throws(BurrowError) in try await self.burrow.conversations.hide(.pair(person)) }
    }

    private func source(_ host: BuildHost, kind: BuildSource.Kind) -> BuildSource {
        let games = items.filter { ($0.choice?.host ?? $0.entry.host) == host.id }.map(\.entry)
        return BuildSource(id: host.id, name: host.name, kind: kind, games: games.sorted { $0.name.resolved().localizedStandardCompare($1.name.resolved()) == .orderedAscending }, engines: engines[host.id] ?? [])
    }

    private func burrowPerson(_ host: PersonRef) -> PersonID? {
        PersonID(host)
    }

    public func reload() async {
        let all = await services.buildClient.hosts()
        hosts = all.filter { $0.origin == .person }
        var engines: [PersonRef: [EngineOffer]] = [:]
        for host in all { engines[host.id] = await services.buildClient.catalog(of: host.id)?.engines }
        self.engines = engines
        folders = all.filter { if case .buildFolder = $0.origin { true } else { false } }
        switch await outcome({ () async throws(Reason) in try await self.services.library.items() }) {
        case .success(let read): items = read
        case .failure(let reason): problem = reason
        }
    }
}
