import Foundation
import PotooInterface
@testable import PotooKeeping
@testable import PotooNxnative
import Testing

@Suite struct ModStartTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("start-\(UUID().uuidString)", isDirectory: true)
    private var build: URL { root.appendingPathComponent("build", isDirectory: true) }

    private func file(_ path: String, _ text: String) throws -> URL {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func overlays(of mod: String, code: URL, needs: ModNeeds) -> [LaunchOverlay] {
        let files = root.appendingPathComponent("mods/\(mod)/romfs", isDirectory: true)
        let entry = WorkshopEntryID(mod)
        return [LaunchOverlay(entry: entry, role: .gameFiles, location: files, needs: needs), LaunchOverlay(entry: entry, role: .codePlugins, location: code, needs: needs)]
    }

    @Test func aModTheBuildCarriesRunsFromItsOwnPlace() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let code = try file("mods/visit/exefs/subsdk9", "code")
        _ = try file("mods/visit/romfs/a", "1")
        _ = try file("build/plugins/subsdk9/exefs/subsdk9", "code")
        _ = try file("build/plugins/subsdk9/exefs/nxnative/subsdk9.patched.bin", "made")
        var start = ModStart.read(overlays(of: "visit", code: code, needs: ModNeeds(wantsLAN: true)), build: build, prepared: true)
        #expect(start.notInBuild.isEmpty)
        #expect(start.lanMod == "visit")
        #expect(start.plugins.map(\.name) == ["subsdk9"])
        let session = root.appendingPathComponent("session", isDirectory: true)
        try start.lay(build: build, in: session)
        #expect(start.overlays.map(\.role) == [.gameFiles])
        let listed = try #require(start.overlays.first?.location)
        #expect(listed.path == session.appendingPathComponent("plugins/subsdk9/romfs").path)
        #expect(FileManager.default.fileExists(atPath: listed.appendingPathComponent("a").path))
        #expect(FileManager.default.fileExists(atPath: listed.deletingLastPathComponent().appendingPathComponent("exefs/nxnative/subsdk9.patched.bin").path))
    }

    @Test func aModTheBuildDoesNotCarryAsksForNothing() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let code = try file("mods/visit/exefs/subsdk9", "newer")
        _ = try file("build/plugins/subsdk9/exefs/subsdk9", "code")
        _ = try file("build/plugins/subsdk9/exefs/nxnative/subsdk9.patched.bin", "made")
        var start = ModStart.read(overlays(of: "visit", code: code, needs: ModNeeds(wantsLAN: true)), build: build, prepared: true)
        #expect(start.notInBuild == ["visit"])
        #expect(start.lanMod == nil)
        #expect(start.plugins.isEmpty)
        try start.lay(build: build, in: root.appendingPathComponent("session", isDirectory: true))
        let listed = try #require(start.overlays.first?.location)
        #expect(!FileManager.default.fileExists(atPath: listed.deletingLastPathComponent().appendingPathComponent("exefs").path))
    }

    @Test func builtInPluginsRunOnlyWhenTheModsAskForThemAll() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let code = try file("mods/visit/exefs/subsdk9", "code")
        _ = try file("build/plugins/subsdk9/exefs/subsdk9", "code")
        let asked = ModStart.read(overlays(of: "visit", code: code, needs: ModNeeds(wantsLAN: true)), build: build, prepared: false)
        #expect(!asked.pluginsOff)
        #expect(asked.lanMod == "visit")
        #expect(ModStart.read([], build: build, prepared: false).pluginsOff)
        #expect(!ModStart.read([], build: build, prepared: true).pluginsOff)
        _ = try file("build/plugins/subsdk8/exefs/subsdk8", "other")
        let partly = ModStart.read(overlays(of: "visit", code: code, needs: ModNeeds(wantsLAN: true)), build: build, prepared: false)
        #expect(partly.pluginsOff)
        #expect(partly.notInBuild == ["visit"])
        #expect(partly.lanMod == nil)
    }

    @Test func aFolderHoldsTheSaveWhileItHasSomething() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let holds = SaveHolds(card: root.appendingPathComponent("sdmc", isDirectory: true))
        try holds.add(["visit/open/*"])
        #expect(!holds.isHolding)
        _ = try file("sdmc/visit/open/host", "x")
        #expect(holds.isHolding)
    }
}
