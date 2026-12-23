import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface
import ZIPFoundation

/// A mod someone shared in a conversation: the entry and its files as one archive.
struct SharedMod {
    var entry: WorkshopEntry
    var archive: Attachment
    var message: MessageID
    var sent: Date
    /// When its author first shared it here, which another author's mod of the same id can't be before.
    var first: Date
}

/// The player's Burrow, while their part of the app is open.
struct Sharing {
    var burrow: Burrow
    /// The file root fetched archives land in, by the name Burrow knows it under.
    var incoming: (root: String, folder: URL)
    var followers: [Task<Void, Never>] = []
}

extension WorkshopModule {
    /// Starts following the player's conversations for mods shared in them. The conversations
    /// are the record: every one is read once, then events bring what arrives.
    public func connect(_ burrow: Burrow, incoming root: String, at folder: URL) async {
        guard sharing == nil else { return }
        var sharing = Sharing(burrow: burrow, incoming: (root, folder))
        let events = burrow.events()
        sharing.followers.append(Task { [weak self] in
            for await event in events {
                await self?.absorb(event)
            }
        })
        sharing.followers.append(Task { [weak self] in
            await self?.readConversations()
        })
        self.sharing = sharing
    }

    public func disconnect() {
        sharing?.followers.forEach { $0.cancel() }
        sharing = nil
        shared = [:]
        hub.send(.items)
    }

    public func publish(_ id: WorkshopEntryID, to audience: Audience) async throws(Reason) {
        guard let sharing else { throw .noOnlineIdentity }
        guard let mod = mods(of: nil).first(where: { $0.identity.id == id }) else { throw Reason.unknownMod.with(["entry": id.rawValue]) }
        var entry = mod.entry
        entry.author = PotooInterface.PersonID(sharing.burrow.identity.me.description)
        entry.published = Date()
        let work = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let archive = try Self.pack(mod, in: work)
        let content = MessageContent.app(AppPayload(kind: KindName(WorkshopEntry.descriptor.name), version: WorkshopEntry.descriptor.version, bytes: try entry.encoded()))
        let draft = Draft(content, attachments: [AttachmentDraft(source: .copy(archive), name: archive.lastPathComponent, mediaType: "application/zip")])
        for scope in try Self.scopes(of: audience) {
            do {
                _ = try await sharing.burrow.conversations.send(draft, to: scope)
            } catch {
                throw Reason(burrow: error)
            }
        }
    }

    public func subscribe(_ id: WorkshopEntryID) async throws(Reason) {
        guard let sharing else { throw .noOnlineIdentity }
        guard let offered = shared[id], let title = offered.entry.games.first else { throw Reason.unknownMod.with(["entry": id.rawValue]) }
        let download = "mods/\(UUID().uuidString)"
        let location = FileLocation(root: sharing.incoming.root, path: "\(download)/mod.zip")
        let work = sharing.incoming.folder.appendingPathComponent(download, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        try await Self.finish(sharing.burrow.files.fetch(offered.archive.file, to: location))
        let opened = try ModSource(sharing.incoming.folder.appendingPathComponent(location.path), scratch: scratch)
        defer { opened.discard() }
        let found = layout.mods(in: opened.folder)
        guard found.count == 1 else { throw Reason.damagedFile.with(["entry": id.rawValue]) }
        _ = try place(found[0], of: title, as: offered.entry)
        hub.send(.items)
    }

    private func readConversations() async {
        guard let burrow = sharing?.burrow else { return }
        let scopes = await MainActor.run { Array(burrow.conversations.list.summaries.keys) }
        for scope in Set(scopes + [.own]) {
            do {
                for message in try await burrow.conversations.messages(of: [KindName(WorkshopEntry.descriptor.name)], in: scope) { absorb(message) }
            } catch {
                Log("workshop").problem("phase=read-shared-mods reason=\(Reason(burrow: error).logged)")
            }
        }
        hub.send(.items)
    }

    private func absorb(_ event: BurrowEvent) {
        switch event {
        case .messageReceived(let message, _, _), .messageChanged(let message):
            if absorb(message) { hub.send(.items) }
        default:
            break
        }
    }

    /// Keeps the newest message of each entry, taking only an entry its sender wrote, and drops
    /// one whose message was taken back. Whoever is sent a mod knows its id, so an id stays its
    /// author's: the one of the copy on this device, or else the one who shared it first.
    @discardableResult
    private func absorb(_ message: Message) -> Bool {
        if let known = shared.first(where: { $0.value.message == message.id }), message.content == .retracted {
            shared[known.key] = nil
            return true
        }
        guard case .app(let payload) = message.content, payload.kind.rawValue == WorkshopEntry.descriptor.name,
              let entry = try? WorkshopEntry.decoded(from: payload.bytes, version: payload.version),
              entry.author?.rawValue == message.sender.description,
              message.attachments.count == 1
        else { return false }
        let known = shared[entry.id]
        var first = message.sentAt
        if let known, known.entry.author == entry.author {
            first = min(first, known.first)
            shared[entry.id]?.first = first
            guard known.sent <= message.sentAt else { return false }
        } else {
            let owner = author(of: entry.id) ?? known.flatMap { $0.first <= first ? $0.entry.author : nil }
            guard owner == nil || owner == entry.author else { return false }
        }
        shared[entry.id] = SharedMod(entry: entry, archive: message.attachments[0], message: message.id, sent: message.sentAt, first: first)
        return true
    }

    /// Whose mod the copy on this device is, when there is one: what the player added is theirs.
    private func author(of id: WorkshopEntryID) -> PotooInterface.PersonID? {
        guard let mod = mods(of: nil).first(where: { $0.identity.id == id }) else { return nil }
        return mod.identity.author ?? sharing.map { PotooInterface.PersonID($0.burrow.identity.me.description) }
    }

    /// The mod's folder as one archive, under the mod's name, without the file this device
    /// keeps beside it.
    private static func pack(_ mod: StoredMod, in work: URL) throws(Reason) -> URL {
        let copy = work.appendingPathComponent(mod.name, isDirectory: true)
        let archive = work.appendingPathComponent("\(mod.name).zip")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: mod.folder, to: copy)
            try? FileManager.default.removeItem(at: copy.appendingPathComponent(ModIdentity.fileName))
            try FileManager.default.zipItem(at: copy, to: archive, shouldKeepParent: true, compressionMethod: .none)
        } catch {
            throw Reason(error)
        }
        return archive
    }

    private static func scopes(of audience: Audience) throws(Reason) -> [Scope] {
        switch audience {
        case .ownDevices:
            return [.own]
        case .group(let group):
            guard let id = BurrowCore.GroupID(group.rawValue) else { throw Reason.malformed.with(["group": group.rawValue]) }
            return [.group(id)]
        case .people(let people):
            return try people.map { person throws(Reason) in
                guard let id = BurrowCore.PersonID(person.rawValue) else { throw Reason.malformed.with(["person": person.rawValue]) }
                return .pair(id)
            }
        }
    }

    private static func finish(_ fetch: any FileFetch) async throws(Reason) {
        for await progress in fetch.progress {
            switch progress.state {
            case .done: return
            case .failed(let error): throw Reason(burrow: error)
            default: continue
            }
        }
        throw Reason.cancelled
    }
}
