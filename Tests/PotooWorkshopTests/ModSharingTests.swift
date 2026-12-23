import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooConsole
import PotooFakes
import PotooInterface
import PotooWorkshop
import Testing
import ZIPFoundation

@Suite("Mods shared through conversations", .timeLimit(.minutes(1)))
struct ModSharingTests {
    static let title: TitleID = "0100AAAA00010000"

    @Test("a mod sent to one's own devices is offered there, fetched with its files, and is the same mod")
    func sharesWithOwnDevices() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mod-sharing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = root.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let fake = await FakeBurrow(.fresh("Mira"))
        await MainActor.run { fake.fileRoots = ["temporary": incoming] }
        let burrow = await fake.burrow
        let mac = try workshop(in: root.appendingPathComponent("mac"))
        let phone = try workshop(in: root.appendingPathComponent("phone"))
        await mac.connect(burrow, incoming: "temporary", at: incoming)

        let picked = root.appendingPathComponent("picked/Night Sky", isDirectory: true)
        try FileManager.default.createDirectory(at: picked.appendingPathComponent("romfs/sky"), withIntermediateDirectories: true)
        try Data("stars".utf8).write(to: picked.appendingPathComponent("romfs/sky/night.bin"))
        try FileManager.default.createDirectory(at: picked.appendingPathComponent("exefs"), withIntermediateDirectories: true)
        try Data("PATCH".utf8).write(to: picked.appendingPathComponent("exefs/A1B2C3D4E5F60718293A4B5C6D7E8F90.ips"))
        let added = try #require(try await mac.add(from: picked, to: Self.title).first)
        try await mac.publish(added.id, to: .ownDevices)

        await phone.connect(burrow, incoming: "temporary", at: incoming)
        for _ in 0..<1000 where await phone.items(for: Self.title).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        let offered = await phone.items(for: Self.title)
        var failure: Reason?
        do throws(Reason) { try await phone.subscribe(added.id) } catch { failure = error }
        let fetched = await phone.items(for: Self.title)
        let onMac = await mac.items(for: Self.title)
        let patch = try? await phone.files(of: added.selections[1])
        await mac.disconnect()
        await phone.disconnect()

        #expect(offered.map(\.onDevice) == [false])
        #expect(offered.first?.entry.id == added.id && offered.first?.entry.parts == added.parts)
        #expect(offered.first?.entry.author?.rawValue == burrow.identity.me.description)
        #expect(onMac.map(\.onDevice) == [true])
        #expect(failure == nil)
        #expect(fetched.map(\.onDevice) == [true])
        #expect(fetched.first?.entry.id == added.id && fetched.first?.entry.parts == added.parts)
        #expect(fetched.first?.entry.name.values["en"] == "Night Sky")
        #expect(patch?.map(\.lastPathComponent) == ["A1B2C3D4E5F60718293A4B5C6D7E8F90.ips"])
    }

    @Test("a shared mod whose name or game leads out of its folder touches nothing outside it")
    func aHostileNameStaysInside() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mod-sharing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = root.appendingPathComponent("app/Documents", isDirectory: true)
        let incoming = root.appendingPathComponent("app/tmp", isDirectory: true)
        for folder in [documents, incoming] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let own = documents.appendingPathComponent("library.sqlite")
        try Data("everything".utf8).write(to: own)
        let fake = await FakeBurrow(.fresh("Mira"))
        await MainActor.run { fake.fileRoots = ["temporary": incoming] }
        let burrow = await fake.burrow
        let phone = try workshop(in: root.appendingPathComponent("phone"))

        let packed = root.appendingPathComponent("packed/Night Sky", isDirectory: true)
        try FileManager.default.createDirectory(at: packed.appendingPathComponent("romfs"), withIntermediateDirectories: true)
        try Data("stars".utf8).write(to: packed.appendingPathComponent("romfs/night.bin"))
        let archive = root.appendingPathComponent("packed.zip")
        try FileManager.default.zipItem(at: packed, to: archive, shouldKeepParent: true)
        let author = PotooInterface.PersonID(burrow.identity.me.description)
        let named = WorkshopEntry(parts: [WorkshopPart(kind: .resourceMod, files: ["sha256:00"])], author: author, name: LocalizedText(["en": "../../../Documents/x"]), games: [Self.title], published: Date())
        let placed = WorkshopEntry(parts: named.parts, author: author, name: LocalizedText(["en": "Night Sky"]), games: ["../../app"], published: Date())
        for entry in [placed, named] {
            let content = MessageContent.app(AppPayload(kind: KindName(WorkshopEntry.descriptor.name), version: WorkshopEntry.descriptor.version, bytes: try entry.encoded()))
            _ = try await burrow.conversations.send(Draft(content, attachments: [AttachmentDraft(source: .copy(archive), name: "mod.zip", mediaType: "application/zip")]), to: .own)
        }
        await phone.connect(burrow, incoming: "temporary", at: incoming)
        for _ in 0..<1000 where await phone.items(for: Self.title).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await phone.items(for: nil).map(\.entry.id) == [named.id])
        await #expect(throws: Reason.self) { try await phone.subscribe(named.id) }
        await phone.disconnect()
        #expect(try Data(contentsOf: own) == Data("everything".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: incoming.appendingPathComponent("mods").path).isEmpty)
    }

    @Test("an update whose files aren't the ones its entry names leaves the working mod in place")
    func aDamagedUpdateKeepsTheMod() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mod-sharing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = root.appendingPathComponent("incoming", isDirectory: true)
        let picked = root.appendingPathComponent("packed/Night Sky", isDirectory: true)
        for folder in [incoming, picked.appendingPathComponent("romfs")] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("stars".utf8).write(to: picked.appendingPathComponent("romfs/night.bin"))
        let fake = await FakeBurrow(.fresh("Mira"))
        await MainActor.run { fake.fileRoots = ["temporary": incoming] }
        let burrow = await fake.burrow
        let phone = try workshop(in: root.appendingPathComponent("phone"))
        let added = try #require(try await phone.add(from: picked, to: Self.title).first)

        try Data("half a st".utf8).write(to: picked.appendingPathComponent("romfs/night.bin"))
        let archive = root.appendingPathComponent("packed.zip")
        try FileManager.default.zipItem(at: picked, to: archive, shouldKeepParent: true)
        let entry = WorkshopEntry(id: added.id, parts: [WorkshopPart(kind: .resourceMod, files: ["sha256:00"])], author: PotooInterface.PersonID(burrow.identity.me.description), name: LocalizedText(["en": "Night Sky"]), games: [Self.title], published: Date())
        let content = MessageContent.app(AppPayload(kind: KindName(WorkshopEntry.descriptor.name), version: WorkshopEntry.descriptor.version, bytes: try entry.encoded()))
        _ = try await burrow.conversations.send(Draft(content, attachments: [AttachmentDraft(source: .copy(archive), name: "mod.zip", mediaType: "application/zip")]), to: .own)
        await phone.connect(burrow, incoming: "temporary", at: incoming)
        var failure: Reason?
        for _ in 0..<1000 where failure?.code != Reason.damagedFile.code {
            do throws(Reason) { try await phone.subscribe(added.id) } catch { failure = error }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(failure?.code == Reason.damagedFile.code)
        let kept = await phone.items(for: Self.title).filter(\.onDevice)
        await phone.disconnect()
        #expect(kept.map(\.entry.parts) == [added.parts])
        #expect(try Data(contentsOf: root.appendingPathComponent("phone/Mods/\(Self.title.rawValue)/Night Sky/romfs/night.bin")) == Data("stars".utf8))
    }

    @Test("a mod's id stays its author's: a friend who knows it can't put a mod of their own in its place")
    func anIDStaysItsAuthors() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mod-sharing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = root.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let fake = await FakeBurrow(.fresh("Mira"))
        let author = await fake.requestFriendship(from: Profile(name: "Author")), other = await fake.requestFriendship(from: Profile(name: "Other"))
        for friend in [author, other] { try await fake.burrow.friends.accept(friend) }
        let phone = try workshop(in: root.appendingPathComponent("phone"))
        await phone.connect(fake.burrow, incoming: "temporary", at: incoming)

        let picked = root.appendingPathComponent("picked/Night Sky", isDirectory: true)
        try FileManager.default.createDirectory(at: picked.appendingPathComponent("romfs"), withIntermediateDirectories: true)
        try Data("stars".utf8).write(to: picked.appendingPathComponent("romfs/night.bin"))
        let mine = try #require(try await phone.add(from: picked, to: Self.title).first)

        let file = try await fake.burrow.files.add(.copy(picked.appendingPathComponent("romfs/night.bin")), readers: .ownDevices)
        func share(_ id: WorkshopEntryID, _ name: String, by friend: BurrowCore.PersonID) async throws {
            let entry = WorkshopEntry(id: id, parts: [WorkshopPart(kind: .resourceMod, files: [Digest("sha256:\(name)")])], author: PotooInterface.PersonID(friend.description), name: LocalizedText(["en": name]), games: [Self.title], published: Date())
            let content = MessageContent.app(AppPayload(kind: KindName(WorkshopEntry.descriptor.name), version: WorkshopEntry.descriptor.version, bytes: try entry.encoded()))
            let archive = Attachment(file: file, name: "mod.zip", mediaType: "application/zip")
            _ = await fake.receive(content, from: friend, attachments: [archive])
        }
        func offered() async -> [String] {
            await phone.items(for: Self.title).filter { !$0.onDevice }.compactMap { $0.entry.name.values["en"] }.sorted()
        }
        try await share(mine.id, "Not Yours", by: other)
        try await share("lantern", "Lantern", by: author)
        try await share("lantern", "Fake Lantern", by: other)
        try await share("lantern", "Lantern 2", by: author)
        try await share("last", "Last", by: author)
        for _ in 0..<1000 where await !offered().contains("Last") { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await offered() == ["Lantern 2", "Last"])
        await phone.disconnect()
    }

    @Test("two readers of one conversation at the same time both get all of it")
    @MainActor
    func twoReadersFinish() async throws {
        let fake = FakeBurrow(.sample)
        let scope = try #require(fake.burrow.conversations.list.items.first?.id)
        let view = await fake.burrow.conversations.open(scope)
        async let first = view.everything()
        async let second = view.everything()
        let (one, other) = await (first, second)
        #expect(one == other)
    }

    private func workshop(in folder: URL) throws -> WorkshopModule {
        WorkshopModule(folder: folder.appendingPathComponent("Mods"), scratch: folder.appendingPathComponent("scratch"), layout: ConsoleMods(), kinds: try Registry(WorkshopKind.standard), platform: .iOS)
    }
}
