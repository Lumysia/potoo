import Foundation
import PotooConsole
import PotooInterface
import Testing

@Suite struct ModLayoutTests {
    private func folder(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mods-\(UUID().uuidString)", isDirectory: true)
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        return root
    }

    @Test func pluginsAndWhatTheModAsksFor() throws {
        let manifest = """
        {"format":1,"name":"Visit","title":"0100000000010000","gameVersions":["1.2.0"],
         "network":{"mode":"lan","tunnels":["100.64.0.0/10","8.0.0.0/8","10.0.0.0/7"]},
         "keepRunningInBackground":true,"needsSDCard":true,"startupLine":"[visit] ok",
         "saveHeldWhile":["visit/open/*","../elsewhere","/absolute"]}
        """
        let root = try folder(["mod/mod.json": manifest, "mod/exefs/subsdk10": "b", "mod/exefs/subsdk9": "a", "mod/exefs/main.npdm": "n", "mod/exefs/nxnative/subsdk9.patched.bin": "x"])
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = ConsoleMods()
        let found = try #require(layout.mods(in: root).first)
        #expect(found.name == "Visit")
        #expect(found.title == "0100000000010000")
        let contents = layout.contents(of: found.folder)
        #expect(contents.parts.map(\.kind) == [.codePlugin])
        #expect(contents.parts.first?.locations.map(\.lastPathComponent) == ["subsdk9", "subsdk10"])
        #expect(contents.parts.first?.replaces == ["exefs/subsdk9", "exefs/subsdk10"])
        #expect(contents.versions == ["1.2.0"])
        #expect(contents.needs == ModNeeds(wantsLAN: true, lanTunnels: ["100.64.0.0/10"], keepsRunning: true, needsStorageCard: true, holdsSaveWhile: ["visit/open/*"], startupLine: "[visit] ok"))
    }

    @Test func modulesThatReplaceTheGamesAreTheirOwnKind() throws {
        let root = try folder(["exefs/main": "a", "mod.json": "{\"format\":2}"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ConsoleMods().contents(of: root).parts.map(\.kind) == [.codeReplacement, "mod-manifest"])
    }
}
