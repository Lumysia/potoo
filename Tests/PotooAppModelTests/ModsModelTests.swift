import Foundation
@testable import PotooAppModel
import PotooConsole
import PotooTestWorld
import PotooFakes
import PotooInterface
import PotooWorkshop
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ModsModelTests {
    private static let title = FakeSamples.lanternValley.title

    private struct Picked {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

        func file(_ name: String, _ text: String) throws -> URL {
            let file = folder.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
            return file
        }

        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    private func model() async throws -> ModsModel {
        let model = ModsModel(title: Self.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        return model
    }

    @Test func aFriendsResourceModIsSubscribedThenEnabledForTheNextLaunch() async throws {
        let model = ModsModel(title: FakeSamples.lanternValley.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        let item = try #require(model.items.first)
        #expect(!model.needsRebuild(item))
        #expect(!item.onDevice)

        await model.subscribe(item)
        #expect(model.failure == nil)
        let subscribed = try #require(model.items.first { $0.entry.id == item.entry.id })
        #expect(subscribed.onDevice)
        #expect(model.isEnabled(subscribed))
        await model.setEnabled(false, subscribed)
        #expect(!model.isEnabled(subscribed))
    }

    @Test func anImportedModIsOnAndReplacesTheOneItConflictsWith() async throws {
        let picked = Picked()
        defer { picked.remove() }
        let model = try await model()
        await model.add(from: try picked.file("night.pak", "stars"))
        await model.add(from: try picked.file("music.pak", "songs"))
        let night = try #require(model.items.first { $0.entry.name.resolved() == "night" })
        let music = try #require(model.items.first { $0.entry.name.resolved() == "music" })
        #expect(model.failure == nil)
        #expect(model.enabled == [night.id, music.id])

        await model.add(from: try picked.file("night.pak", "more stars"))
        let newer = try #require(model.items.first { $0.entry.name.resolved() == "night" && $0.id != night.id })
        #expect(model.failure == nil)
        #expect(model.enabled == [music.id, newer.id])
        #expect(model.displacer(of: try #require(model.items.first { $0.id == night.id }))?.id == newer.id)
        #expect(model.displacer(of: newer) == nil)
        #expect(model.displacer(of: music) == nil)
    }

    @Test func anImportedCodeModIsOnAndWaitsForUpdate() async throws {
        let picked = Picked()
        defer { picked.remove() }
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let model = ModsModel(title: Self.title, services: services)
        await model.reload()
        await model.add(from: try picked.file("boats.ips", "patch"))
        let boats = try #require(model.items.first { $0.entry.name.resolved() == "boats" })
        #expect(model.needsRebuild(boats))
        #expect(!model.asksBeforeGetting(boats))
        #expect(model.isEnabled(boats))
        #expect(await services.installer.state(of: Self.title).preparation == nil)
    }

    @Test func aCodeModPutInTheFolderByHandShowsUpdateOnceOnAndAgainWhenItsFilesAreReplaced() async throws {
        let picked = Picked()
        defer { picked.remove() }
        var services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let workshop = WorkshopModule(folder: picked.folder.appending(path: "Mods"), scratch: picked.folder.appending(path: "scratch"), layouts: ByPlatform([(.nintendoSwitch, ConsoleMods())]), kinds: services.workshopKinds, platform: .iOS, settling: .milliseconds(20))
        services.workshop = workshop
        let title = Self.title
        #expect(await services.installer.state(of: title).update?.changes.contains(.codeMods) != true)
        let patch = try picked.file("Mods/\(title.rawValue)/Boats/exefs/fix.ips", "PATCH")
        await workshop.look()
        let model = ModsModel(title: title, services: services)
        await model.reload()
        let boats = try #require(model.items.first { $0.onDevice })
        #expect(!model.isEnabled(boats))
        #expect(model.needsRebuild(boats))

        await model.setEnabled(true, boats)
        #expect(model.failure == nil)
        #expect(await services.installer.state(of: title).update?.changes.contains(.codeMods) == true)
        #expect(await services.installer.state(of: title).preparation == nil)

        let before = try #require(await services.library.choice(for: title)).mods
        try FileManager.default.removeItem(at: patch.deletingLastPathComponent().deletingLastPathComponent())
        _ = try picked.file("Mods/\(title.rawValue)/Boats/exefs/fix.ips", "A NEWER PATCH")
        await workshop.look()
        await services.renewMods()
        let after = try #require(await services.library.choice(for: title)).mods
        #expect(after.map(\.entry) == before.map(\.entry))
        #expect(after.map(\.files) != before.map(\.files))
        #expect(try await workshop.files(of: try #require(after.first)).count == 1)
        #expect(await services.installer.state(of: title).preparation == nil)

        try FileManager.default.removeItem(at: patch.deletingLastPathComponent().deletingLastPathComponent())
        await workshop.look()
        await services.renewMods()
        #expect(await services.library.choice(for: title)?.mods.isEmpty == true)
    }

    @Test func ofModsInOnePackThatConflictOnlyOneIsOnAndOneForAnotherVersionStaysOff() async throws {
        let picked = Picked()
        defer { picked.remove() }
        var services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let workshop = WorkshopModule(folder: picked.folder.appending(path: "Mods"), scratch: picked.folder.appending(path: "scratch"), layouts: ByPlatform([(.nintendoSwitch, ConsoleMods())]), kinds: services.workshopKinds, platform: .iOS)
        services.workshop = workshop
        let model = ModsModel(title: Self.title, services: services)
        await model.reload()
        for (path, text) in ["Blue/romfs/sky.bin": "blue", "Red/romfs/sky.bin": "red", "Old/exefs/FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF.ips": "PATCH"] {
            _ = try picked.file("Pack/\(path)", text)
        }
        let pack = picked.folder.appending(path: "Pack")
        func item(_ name: String) throws -> WorkshopItem { try #require(model.items.first { $0.entry.name.resolved() == name }) }

        await model.add(from: pack)
        #expect(model.failure == nil)
        #expect(model.enabled == [try item("Blue").id])
        #expect(model.displacer(of: try item("Red"))?.id == (try item("Blue").id))
        #expect(!model.fits(try item("Old")))

        await model.setEnabled(false, try item("Blue"))
        await model.setEnabled(true, try item("Red"))
        await model.add(from: pack)
        #expect(model.failure == nil)
        #expect(model.enabled == [try item("Red").id])

        var choice = try #require(await services.library.choice(for: Self.title))
        choice.mods = try item("Old").entry.selections
        try await services.library.choose(choice)
        await model.reload()
        await model.add(from: pack.appending(path: "Red"))
        #expect(model.failure == nil)
        #expect(model.enabled == [try item("Red").id])
    }

    @Test func aModImportedBeforeTheGameIsHereStaysOffWithoutAFailure() async throws {
        let picked = Picked()
        defer { picked.remove() }
        let model = ModsModel(title: FakeSamples.harborRacers.title, services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        #expect(model.build == nil)
        await model.add(from: try picked.file("night.pak", "stars"))
        #expect(model.failure == nil)
        #expect(model.items.contains { $0.entry.name.resolved() == "night" })
        #expect(model.enabled.isEmpty)
    }

    @Test func onlyTheModsAnEngineCanUseAreOffered() async throws {
        var services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let runtime = try #require(services.engines.all.first).runtime
        services.engines = try EngineRegistry([EngineDescriptor(id: "ports", name: "Ports", runtime: runtime, mods: []), EngineDescriptor(id: "full", name: "Full", runtime: runtime)])
        let model = ModsModel(title: FakeSamples.lanternValley.title, services: services)
        await model.reload()
        await model.subscribe(try #require(model.items.first))
        #expect(model.applied(by: "full").count == 1)
        #expect(model.applied(by: nil).count == 1)
        #expect(model.applied(by: "ports").isEmpty)
    }
}
