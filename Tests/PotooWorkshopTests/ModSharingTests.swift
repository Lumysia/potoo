import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooConsole
import PotooFakes
import PotooInterface
import PotooWorkshop
import Testing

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
