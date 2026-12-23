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

    let service: BuildService
    let burrow: Burrow
    let incoming: URL
    let ownerFile: StoredFile<KnownOwner>
    /// The `offer` of the catalog each friend was sent last.
    var offers: [BurrowCore.PersonID: Digest] = [:]
    var arrivals: [BuildRequestID: Arrival] = [:]
    /// One element whenever who asks for or has the host's service may have changed.
    public nonisolated let peopleChanges: AsyncStream<Void>
    private let peopleChanged: AsyncStream<Void>.Continuation

    /// `ownerFile` remembers who the owner turned out to be, so a used invite isn't looked up again.
    public init(service: BuildService, burrow: Burrow, incoming: URL, ownerFile: URL) {
        self.service = service
        self.burrow = burrow
        self.incoming = incoming
        self.ownerFile = StoredFile(ownerFile)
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
                try? await Task.sleep(for: StatusFreshness.interval)
            }
        }
        defer { ticker.cancel() }
        defer { stopArrivals() }
        for await event in events {
            switch event {
            case .appMessageReceived(let message, let isFromMe):
                if !isFromMe, await isFriend(message.sender) { await handle(message) }
            case .friendAccepted(let person):
                await catchUp(with: person)
                peopleChanged.yield()
            case .friendRemoved(let person):
                stopArrivals(from: PotooInterface.PersonID(person.description))
                peopleChanged.yield()
            case .friendRequestReceived, .profileChanged:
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
        if let known = knownOwner(), known.owner == owner,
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
                do throws(Reason) {
                    try ownerFile.write(KnownOwner(owner: owner, person: introduction.person.description))
                } catch {
                    Self.log("the owner couldn't be kept: \(error)")
                }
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

    func catchUp(with friend: BurrowCore.PersonID) async {
        let orders: [Message], reports: [Message], catalogs: [Message]
        do {
            let conversations = burrow.conversations
            orders = try await conversations.messages(of: [KindName(BuildRequest.descriptor.name), KindName(BuildCancel.descriptor.name)], in: .pair(friend))
            reports = try await conversations.messages(of: [KindName(HeldChunks.descriptor.name)], in: .pair(friend))
            catalogs = try await conversations.messages(of: [KindName(HostCatalog.descriptor.name), KindName(LongHostCatalog.descriptor.name)], in: .pair(friend), newest: 1)
        } catch {
            Self.log("messages of \(friend.shortCode) not read: \(error)")
            return
        }
        for message in orders + Self.newest(reports) where message.sender == friend { await handle(message) }
        offers[friend] = catalogs.last { $0.sender != friend }.flatMap(Self.offer(in:))
        await sendCatalog(to: friend)
    }

    static func newest(_ reports: [Message]) -> [Message] {
        var newest: [PotooInterface.DeviceID: Message] = [:]
        for message in reports {
            guard case .app(let payload) = message.content, let held = try? HeldChunks.decoded(from: payload.bytes, version: payload.version) else { continue }
            newest[held.device] = message
        }
        return Array(newest.values)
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
        var activity: HostActivity
        do {
            activity = try await service.activity()
        } catch {
            Self.log("the activity couldn't be read: \(error)")
            return HostActivity()
        }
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
                offers[person] = nil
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
        knownOwner()?.person
    }

    private func knownOwner() -> KnownOwner? {
        do throws(Reason) {
            return try ownerFile.read()
        } catch {
            Self.log("the owner couldn't be read: \(error)")
            return nil
        }
    }

    /// Sends every friend the catalog when what the host offers has changed.
    public func catalogChanged() async {
        for friend in await friends() { await sendCatalog(to: friend) }
    }

    func sendCatalog(to friend: BurrowCore.PersonID) async {
        do {
            let catalog = try await service.catalog()
            let offer = try catalog.offer
            guard offers[friend] != offer else { return }
            try await send(catalog, offering: offer, to: friend)
            offers[friend] = offer
            Self.log("catalog with \(catalog.games.count) games sent to \(friend.shortCode)")
        } catch {
            Self.log("catalog not sent to \(friend.shortCode): \(error)")
        }
    }

    /// Sends the catalog as a message, or as a file with one when it is longer than a message may be.
    func send(_ catalog: HostCatalog, offering offer: Digest, to friend: BurrowCore.PersonID) async throws {
        let bytes = try Wire.encode(catalog)
        guard bytes.count > HostCatalog.descriptor.maximumBytes else { return try await send(HostCatalog.self, bytes, to: friend) }
        let file = FileManager.default.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try bytes.write(to: file)
        let announcement = LongHostCatalog(offer: offer, published: catalog.published)
        try await send(LongHostCatalog.self, announcement.encoded(), with: [AttachmentDraft(source: .copy(file), name: "catalog.json", mediaType: "application/json")], to: friend)
    }

    func send<Kind: PotooInterface.DataKind>(_ kind: Kind.Type, _ bytes: Data, with attachments: [AttachmentDraft] = [], to friend: BurrowCore.PersonID) async throws {
        let content = MessageContent.app(AppPayload(kind: KindName(Kind.descriptor.name), version: Kind.descriptor.version, bytes: bytes))
        _ = try await burrow.conversations.send(Draft(content, attachments: attachments), to: .pair(friend))
    }

    /// The offer of the catalog a message brings, nil for any other message.
    static func offer(in message: Message) -> Digest? {
        guard case .app(let payload) = message.content else { return nil }
        return switch payload.kind.rawValue {
        case HostCatalog.descriptor.name: try? HostCatalog.decoded(from: payload.bytes, version: payload.version).offer
        case LongHostCatalog.descriptor.name: try? LongHostCatalog.decoded(from: payload.bytes, version: payload.version).offer
        default: nil
        }
    }
}

struct KnownOwner: Codable {
    var owner: String
    var person: String
}
