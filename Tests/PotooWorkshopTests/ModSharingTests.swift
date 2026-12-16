import BurrowCore
import BurrowFake
import Foundation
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
        for _ in 0..<200 where await phone.items(for: Self.title).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        let offered = try #require(await phone.items(for: Self.title).first)
        #expect(!offered.onDevice)
        #expect(offered.entry.id == added.id && offered.entry.parts == added.parts)
        #expect(offered.entry.author?.rawValue == burrow.identity.me.description)
        #expect(await mac.items(for: Self.title).map(\.onDevice) == [true])

        try await phone.subscribe(added.id)
        let fetched = try #require(await phone.items(for: Self.title).first)
        #expect(await phone.items(for: Self.title).count == 1)
        #expect(fetched.onDevice && fetched.entry.id == added.id && fetched.entry.parts == added.parts)
        #expect(fetched.entry.name.values["en"] == "Night Sky")
        let patch = try await phone.files(of: fetched.entry.selections[1])
        #expect(patch.map(\.lastPathComponent) == ["A1B2C3D4E5F60718293A4B5C6D7E8F90.ips"])
        await mac.disconnect()
        await phone.disconnect()
    }

    private func workshop(in folder: URL) throws -> WorkshopModule {
        WorkshopModule(folder: folder.appendingPathComponent("Mods"), scratch: folder.appendingPathComponent("scratch"), layout: ConsoleMods(), kinds: try Registry(WorkshopKind.standard), platform: .iOS)
    }
}
