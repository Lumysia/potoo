import BurrowCore
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooInterface

/// Runs a build host as a person in Burrow: it builds for its friends, reads their requests,
/// cancels and kept-chunk reports from each pair conversation, keeps every friend's catalog
/// current, and keeps its status fresh while it runs.
public actor BuildHostServer {
    /// The Burrow file root code mods a device attaches to its request are fetched into.
    public static let incomingRoot = "incoming"
    static let statusInterval: Duration = .seconds(30)

    let service: BuildService
    let burrow: Burrow
    let incoming: URL
    let ownerFile: URL
    var catalogs: [BurrowCore.PersonID: HostCatalog] = [:]
    /// One element whenever who asks for or has the host's service may have changed.
    public nonisolated let peopleChanges: AsyncStream<Void>
    private let peopleChanged: AsyncStream<Void>.Continuation

    /// `ownerFile` remembers who the owner turned out to be, so a used invite isn't looked up again.
    public init(service: BuildService, burrow: Burrow, incoming: URL, ownerFile: URL) {
        self.service = service
        self.burrow = burrow
        self.incoming = incoming
        self.ownerFile = ownerFile
        (peopleChanges, peopleChanged) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    /// Serves until the task is cancelled. A request that arrived while the host was down is in
    /// its conversation and is taken on start; the service drops one it already has.
    /// `owner` is the owner's invite link or friend code; the host asks them to be friends until
    /// they are.
    public func run(owner: String?) async throws(Reason) {
        let events = burrow.events()
        try await service.resume()
        let befriending = Task { if let owner { await self.befriend(owner) } }
        defer { befriending.cancel() }
        for friend in await friends() { await catchUp(with: friend) }
        let ticker = Task { [service] in
            while !Task.isCancelled {
                await service.flush()
                await service.announce()
                try? await Task.sleep(for: Self.statusInterval)
            }
        }
        defer { ticker.cancel() }
        for await event in events {
            switch event {
            case .appMessageReceived(let message, let isFromMe):
                if !isFromMe, await isFriend(message.sender) { await handle(message) }
            case .friendAccepted(let person):
                await catchUp(with: person)
                peopleChanged.yield()
            case .friendRequestReceived, .friendRemoved, .profileChanged:
                peopleChanged.yield()
            default:
                break
            }
        }
    }

    /// Sends the host's friend request to its owner once, trying again while the network can't
    /// find them yet. An invite link carries the owner's addresses, so it works where the finding
    /// boards can't be reached; a friend code needs them.
    func befriend(_ owner: String) async {
        if let known = try? JSONDecoder().decode(KnownOwner.self, from: Data(contentsOf: ownerFile)), known.owner == owner,
           let person = BurrowCore.PersonID(known.person) {
            let relation = await relation(of: person)
            if relation == .friend || relation == .requestSent { return }
        }
        var delay: Duration = .seconds(5)
        while !Task.isCancelled {
            do throws(BurrowError) {
                let introduction: Introduction
                if let link = URL(string: owner), link.scheme != nil {
                    introduction = try await burrow.friends.lookUp(invite: link)
                } else if let code = FriendCode(owner) {
                    introduction = try await burrow.friends.lookUp(code: code)
                } else {
                    Self.log("owner is neither an invite link nor a friend code")
                    return
                }
                let relation = await MainActor.run { [burrow] in burrow.friends.directory.person(introduction.person)?.relation }
                if relation != .friend, relation != .requestSent { try await burrow.friends.sendRequest(to: introduction) }
                try? JSONEncoder().encode(KnownOwner(owner: owner, person: introduction.person.description)).write(to: ownerFile, options: .atomic)
                Self.log("owner \(introduction.person.shortCode): \(relation.map { "\($0)" } ?? "request sent")")
                return
            } catch {
                Self.log("owner lookup failed: \(error); again in \(delay)")
            }
            try? await Task.sleep(for: delay)
            delay = min(delay * 2, .seconds(300))
        }
    }

    public static func log(_ line: String) {
        FileHandle.standardError.write(Data("\(Date().formatted(.iso8601)) \(line)\n".utf8))
    }

    func relation(of person: BurrowCore.PersonID) async -> Relation? {
        await MainActor.run { [burrow] in burrow.friends.directory.person(person)?.relation }
    }

    func friends() async -> [BurrowCore.PersonID] {
        await MainActor.run { [burrow] in burrow.friends.directory.friends.map(\.id) }
    }

    func isFriend(_ person: BurrowCore.PersonID) async -> Bool {
        await MainActor.run { [burrow] in burrow.friends.directory.person(person)?.relation == .friend }
    }

    /// Takes every request, cancel and report a friend sent, and sends the catalog when the last
    /// one this host sent them differs from what it offers now.
    func catchUp(with friend: BurrowCore.PersonID) async {
        let messages: [Message]
        do {
            messages = try await burrow.conversations.appMessages(in: .pair(friend))
        } catch {
            Self.log("messages of \(friend.shortCode) not read: \(error)")
            return
        }
        for message in messages where message.sender == friend { await handle(message) }
        let sent = messages.last { message in
            guard message.sender != friend, case .app(let payload) = message.content else { return false }
            return payload.kind.rawValue == HostCatalog.descriptor.name
        }
        catalogs[friend] = sent.flatMap { message -> HostCatalog? in
            guard case .app(let payload) = message.content else { return nil }
            return try? HostCatalog.decoded(from: payload.bytes, version: payload.version)
        }
        await sendCatalog(to: friend)
    }

    /// Everyone besides the owner who asked to be the host's friend or is one. The host's friends
    /// are the people it serves, so this list is who is allowed and who waits to be.
    public func people() async -> [HostPerson] {
        let owner = owner()
        return await MainActor.run { [burrow] in
            let directory = burrow.friends.directory
            return (directory.requests.map { ($0, false) } + directory.friends.map { ($0, true) })
                .filter { $0.0.id.description != owner }
                .map { HostPerson(id: $0.0.id.description, name: $0.0.profile.name, isAllowed: $0.1) }
        }
    }

    /// Carries out an order of the owner's: one about a person here, the rest by the service.
    public func carryOut(_ order: HostOrder) async {
        if case .answer(let person, let allow) = order {
            await answer(person, allow: allow)
        } else {
            do {
                try await service.carryOut(order)
            } catch {
                Self.log("order failed: \(error)")
            }
        }
    }

    /// What the host is doing and holds, with the people who asked named as its friends list
    /// names them.
    public func activity() async -> HostActivity {
        guard var activity = try? await service.activity() else { return HostActivity() }
        let ids = Set(activity.jobs.flatMap(\.askedBy))
        let names = await MainActor.run { [burrow] in
            Dictionary(uniqueKeysWithValues: ids.map { id in (id, BurrowCore.PersonID(id).flatMap { burrow.friends.directory.person($0)?.profile.name } ?? String(id.prefix(8))) })
        }
        for index in activity.jobs.indices {
            activity.jobs[index].askedBy = activity.jobs[index].askedBy.map { names[$0] ?? $0 }
        }
        return activity
    }

    /// A waiting request is taken or declined, and someone allowed before is removed. The owner
    /// is never removed this way.
    func answer(_ asked: String, allow: Bool) async {
        guard let person = BurrowCore.PersonID(asked), asked != owner() else { return }
        do throws(BurrowError) {
            switch (await relation(of: person), allow) {
            case (.requestReceived, true):
                try await burrow.friends.accept(person)
                Self.log("\(person.shortCode) allowed")
                await catchUp(with: person)
            case (.requestReceived, false):
                try await burrow.friends.decline(person)
                Self.log("\(person.shortCode) declined")
            case (.friend, false):
                try await burrow.friends.remove(person)
                catalogs[person] = nil
                Self.log("\(person.shortCode) removed")
            default:
                break
            }
        } catch {
            Self.log("answer about \(person.shortCode) failed: \(error)")
        }
        peopleChanged.yield()
    }

    func owner() -> String? {
        (try? JSONDecoder().decode(KnownOwner.self, from: Data(contentsOf: ownerFile)))?.person
    }

    /// Sends every friend the catalog when what the host offers has changed.
    public func catalogChanged() async {
        for friend in await friends() { await sendCatalog(to: friend) }
    }

    func sendCatalog(to friend: BurrowCore.PersonID) async {
        guard let catalog = try? await service.catalog() else { return }
        if let last = catalogs[friend], Self.sameOffer(last, catalog) { return }
        guard let bytes = try? catalog.encoded() else { return }
        let content = MessageContent.app(AppPayload(kind: KindName(HostCatalog.descriptor.name), version: HostCatalog.descriptor.version, bytes: bytes))
        guard (try? await burrow.conversations.send(Draft(content), to: .pair(friend))) != nil else { return }
        catalogs[friend] = catalog
        Self.log("catalog with \(catalog.games.count) games sent to \(friend.shortCode)")
    }

    static func sameOffer(_ lhs: HostCatalog, _ rhs: HostCatalog) -> Bool {
        lhs.games == rhs.games && lhs.engine == rhs.engine && lhs.engineCommit == rhs.engineCommit && lhs.targets == rhs.targets && lhs.settings == rhs.settings
    }

    func handle(_ message: Message) async {
        guard case .app(let payload) = message.content else { return }
        let person = PotooInterface.PersonID(message.sender.description)
        switch payload.kind.rawValue {
        case BuildRequest.descriptor.name:
            guard let request = try? BuildRequest.decoded(from: payload.bytes, version: payload.version) else { return }
            Self.log("request \(request.id) from \(message.sender.shortCode) for \(request.manifest.title) \(request.manifest.target.platform)")
            do {
                try await importMods(of: request, from: message.attachments)
                try await service.receive(request, from: person)
            } catch {
                Self.log("request \(request.id) refused: \(error)")
                await refuse(request, of: person, because: Reason(error))
            }
        case BuildCancel.descriptor.name:
            guard let cancel = try? BuildCancel.decoded(from: payload.bytes, version: payload.version) else { return }
            try? await service.cancel(cancel.request, from: person)
        case HeldChunks.descriptor.name:
            guard let held = try? HeldChunks.decoded(from: payload.bytes, version: payload.version) else { return }
            try? await service.hold(held, from: person)
        default:
            break
        }
    }

    /// Fetches the code mod files a request carries and adds them to the host's sources; each
    /// must be one the manifest names.
    func importMods(of request: BuildRequest, from attachments: [Attachment]) async throws(Reason) {
        for attachment in attachments {
            let location = FileLocation(root: Self.incomingRoot, path: "\(attachment.file.id.description)/\(URL(filePath: attachment.name).lastPathComponent)")
            let fetch = burrow.files.fetch(attachment.file, to: location)
            try await Self.finish(fetch)
            let file = incoming.appending(path: location.path)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            let digest = try await service.importSource(file)
            guard request.manifest.codeMods.contains(digest) else {
                throw Reason.malformed.with(["mod": digest.rawValue])
            }
        }
    }

    static func finish(_ fetch: any FileFetch) async throws(Reason) {
        for await progress in fetch.progress {
            switch progress.state {
            case .done: return
            case .failed(let error): throw Reason(burrow: error)
            default: continue
            }
        }
        throw Reason.cancelled
    }

    func refuse(_ request: BuildRequest, of person: PotooInterface.PersonID, because reason: Reason) async {
        guard let friend = BurrowCore.PersonID(person.rawValue),
              let bytes = try? BuildFinished(request: request.id, result: .failed(step: "receive", logTail: [], reason: reason)).encoded() else { return }
        let content = MessageContent.app(AppPayload(kind: KindName(BuildFinished.descriptor.name), version: BuildFinished.descriptor.version, bytes: bytes))
        _ = try? await burrow.conversations.send(Draft(content), to: .pair(friend))
    }
}

struct KnownOwner: Codable {
    var owner: String
    var person: String
}
