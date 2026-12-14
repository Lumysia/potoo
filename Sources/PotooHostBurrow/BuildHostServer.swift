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
    var catalogs: [BurrowCore.PersonID: HostCatalog] = [:]

    public init(service: BuildService, burrow: Burrow, incoming: URL) {
        self.service = service
        self.burrow = burrow
        self.incoming = incoming
    }

    /// Serves until the task is cancelled. A request that arrived while the host was down is in
    /// its conversation and is taken on start; the service drops one it already has.
    public func run(owner: FriendCode?) async throws(Reason) {
        let events = burrow.events()
        try await service.resume()
        if let owner { await befriend(owner) }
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
            case .messageReceived(let message, _, let isFromMe):
                if !isFromMe, await isFriend(message.sender) { await handle(message) }
            case .friendAccepted(let person):
                await catchUp(with: person)
            default:
                break
            }
        }
    }

    /// Sends the host's friend request to the person with `code`, once.
    func befriend(_ code: FriendCode) async {
        guard let introduction = try? await burrow.friends.lookUp(code: code) else { return }
        let relation = await MainActor.run { [burrow] in burrow.friends.directory.person(introduction.person)?.relation }
        guard relation != .friend, relation != .requestSent else { return }
        try? await burrow.friends.sendRequest(to: introduction)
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
        let messages = await history(with: friend)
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

    func history(with friend: BurrowCore.PersonID) async -> [Message] {
        await burrow.conversations.open(.pair(friend)).everything()
    }

    func sendCatalog(to friend: BurrowCore.PersonID) async {
        guard let catalog = try? await service.catalog() else { return }
        if let last = catalogs[friend], Self.sameOffer(last, catalog) { return }
        guard let bytes = try? catalog.encoded() else { return }
        let content = MessageContent.app(AppPayload(kind: KindName(HostCatalog.descriptor.name), version: HostCatalog.descriptor.version, bytes: bytes))
        guard (try? await burrow.conversations.send(Draft(content), to: .pair(friend))) != nil else { return }
        catalogs[friend] = catalog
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
            do {
                try await importMods(of: request, from: message.attachments)
                try await service.receive(request, from: person)
            } catch {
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
            let location = FileLocation(root: Self.incomingRoot, path: attachment.file.id.description)
            let fetch = burrow.files.fetch(attachment.file, to: location)
            try await Self.finish(fetch)
            let file = incoming.appending(path: location.path)
            defer { try? FileManager.default.removeItem(at: file) }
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
