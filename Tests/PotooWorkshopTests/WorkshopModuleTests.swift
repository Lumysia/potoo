import Foundation
import PotooConsole
import PotooFakes
import PotooInterface
import PotooWorkshop
import Testing
import ZIPFoundation

@Suite("Mods on this device")
struct WorkshopModuleTests {
    static let title: TitleID = "0100AAAA00010000"
    static let build: GameBuildID = "A1B2C3D4E5F60718293A4B5C6D7E8F9011223344"

    struct Rig {
        let root: URL
        let workshop: WorkshopModule
        let library: FakeGameLibrary

        init(capabilities: Set<Capability> = [.resourceMods, .codeMods], platform: Platform = .iOS, version: String? = nil) async throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("workshop-tests-\(UUID().uuidString)", isDirectory: true)
            workshop = WorkshopModule(folder: root.appendingPathComponent("Mods"), scratch: root.appendingPathComponent("scratch"), layouts: ByPlatform([(.nintendoSwitch, ConsoleMods())]), kinds: try Registry(WorkshopKind.standard), platform: platform)
            library = FakeGameLibrary(world: FakeWorld(), person: "player")
            await workshop.use(library, version: { _ in version }) { _ in capabilities }
        }

        func picked(_ name: String, _ files: [String: String]) throws -> URL {
            let folder = root.appendingPathComponent("picked/\(UUID().uuidString)/\(name)", isDirectory: true)
            for (path, text) in files {
                let file = folder.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
            return folder
        }

        func finish() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test("a game of a platform without mods takes none")
    func anotherPlatformsGame() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let picked = try rig.picked("Night Sky", ["romfs/sky/night.bin": "stars"])
        await #expect(throws: Reason.noModFound) { try await rig.workshop.add(from: picked, to: "OTHER-1") }
    }

    @Test("a mod's game files and code patches become one entry with a part for each")
    func addsAFolder() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let picked = try rig.picked("Night Sky", ["romfs/sky/night.bin": "stars", "exefs/\(Self.build.rawValue).ips": "PATCH", "readme.txt": "hello"])
        let entry = try #require(try await rig.workshop.add(from: picked, to: Self.title).first)
        #expect(entry.name.values["en"] == "Night Sky")
        #expect(entry.parts.map(\.kind) == [.resourceMod, .codePatch])
        #expect(entry.builds == [Self.build])
        #expect(entry.author == nil)
        let items = await rig.workshop.items(for: Self.title)
        #expect(items.map(\.entry) == [entry])
        #expect(items.first?.problem == nil)

        let selections = try await rig.workshop.modSet([entry.id], for: Self.title, build: Self.build)
        #expect(selections.map(\.kind) == [.resourceMod, .codePatch])
        let patches = try await rig.workshop.files(of: selections[1])
        #expect(patches.map(\.lastPathComponent) == ["\(Self.build.rawValue).ips"])
        #expect(selections[1].files == [Digest.sha256(of: Data("PATCH".utf8))])
    }

    @Test("an archive laid out for a console's card holds one mod per folder, and one for another game is refused")
    func addsAnArchive() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let tree = try rig.picked("pack", [
            "atmosphere/contents/\(Self.title.rawValue)/romfs/ui/font.bin": "font",
            "atmosphere/exefs_patches/Sixty/\(Self.build.rawValue).ips": "PATCH",
        ])
        let archive = rig.root.appendingPathComponent("Fonts and Sixty.zip")
        try FileManager.default.zipItem(at: tree, to: archive, shouldKeepParent: false)
        let entries = try await rig.workshop.add(from: archive, to: Self.title)
        #expect(entries.map { $0.name.values["en"] } == ["Fonts and Sixty", "Sixty"])
        #expect(entries.map { $0.parts.map(\.kind) } == [[.resourceMod], [.codePatch]])

        await #expect(throws: Reason.modForAnotherGame.with(["mod": "Fonts and Sixty"])) {
            _ = try await rig.workshop.add(from: archive, to: "0100BBBB00020000")
        }
        await #expect(throws: Reason.noModFound) {
            _ = try await rig.workshop.add(from: try rig.picked("notes", ["readme.txt": "nothing"]), to: Self.title)
        }
    }

    @Test("two mods bringing the same game file can't be used together, and the refusal names the file")
    func refusesAConflict() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let night = try #require(try await rig.workshop.add(from: try rig.picked("Night", ["romfs/sky/a.bin": "1", "romfs/sky/b.bin": "1"]), to: Self.title).first)
        let dusk = try #require(try await rig.workshop.add(from: try rig.picked("Dusk", ["romfs/sky/b.bin": "2"]), to: Self.title).first)
        let music = try #require(try await rig.workshop.add(from: try rig.picked("Music", ["romfs/sound/a.bin": "3"]), to: Self.title).first)
        await #expect(throws: Reason.modConflict.with(["entry": dusk.id.rawValue, "mod": "Dusk", "with": "Night", "file": "sky/b.bin"])) {
            _ = try await rig.workshop.modSet([night.id, dusk.id], for: Self.title, build: Self.build)
        }
        #expect(try await rig.workshop.modSet([night.id, music.id], for: Self.title, build: Self.build).map(\.entry) == [night.id, music.id])
        let conflicts = await rig.workshop.items(for: Self.title).reduce(into: [:]) { $0[$1.id] = $1.conflicts }
        #expect(conflicts == [night.id: [dusk.id], dusk.id: [night.id], music.id: []])
    }

    @Test("a code patch made for another version of the game is refused, and one whose name is shorter than the build still fits")
    func fitsByBuild() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let other = try #require(try await rig.workshop.add(from: try rig.picked("Old", ["exefs/FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF.ips": "PATCH"]), to: Self.title).first)
        let text = "@nsobid-\(Self.build.rawValue.prefix(32).lowercased())\n@enabled\n00001000 1F2003D5\n"
        let short = try #require(try await rig.workshop.add(from: try rig.picked("Short", ["exefs/fix.pchtxt": text]), to: Self.title).first)
        await #expect(throws: Reason.modDoesNotFit.with(["entry": other.id.rawValue, "mod": "Old"])) {
            _ = try await rig.workshop.modSet([other.id], for: Self.title, build: Self.build)
        }
        #expect(try await rig.workshop.modSet([short.id], for: Self.title, build: Self.build).count == 1)
    }

    @Test("a mod with code of its own needs an engine that loads it, on a phone as on a Mac")
    func codeOfItsOwn() async throws {
        let files = ["romfs/a.bin": "1", "exefs/subsdk9": "code"]
        let without = try await Rig()
        defer { without.finish() }
        let entry = try #require(try await without.workshop.add(from: try without.picked("Plugin", files), to: Self.title).first)
        let unsupported = Reason.modPartUnsupported.with(["kind": "code-plugin", "mod": "Plugin"])
        await #expect(throws: unsupported) {
            _ = try await without.workshop.modSet([entry.id], for: Self.title, build: Self.build)
        }
        for platform in [Platform.iOS, .macOS] {
            let rig = try await Rig(capabilities: [.resourceMods, .codeMods, .codePlugins], platform: platform)
            defer { rig.finish() }
            let here = try #require(try await rig.workshop.add(from: try rig.picked("Plugin", files), to: Self.title).first)
            #expect(try await rig.workshop.modSet([here.id], for: Self.title, build: Self.build).map(\.kind) == [.resourceMod, .codePlugin])
        }
    }

    @Test("a mod that names game versions fits only those")
    func versionsItNames() async throws {
        let rig = try await Rig(version: "1.1.0")
        defer { rig.finish() }
        let entry = try #require(try await rig.workshop.add(from: try rig.picked("Later", ["romfs/a.bin": "1", "mod.json": "{\"format\":1,\"gameVersions\":[\"1.2.0\"]}"]), to: Self.title).first)
        await #expect(throws: Reason.modDoesNotFit.with(["entry": entry.id.rawValue, "mod": "Later"])) {
            _ = try await rig.workshop.modSet([entry.id], for: Self.title, build: Self.build)
        }
    }

    @Test("adding a mod again under its name replaces its files and keeps it the same mod; removing deletes it")
    func replacesAndRemoves() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let first = try #require(try await rig.workshop.add(from: try rig.picked("Night", ["romfs/a.bin": "1"]), to: Self.title).first)
        let second = try #require(try await rig.workshop.add(from: try rig.picked("Night", ["romfs/a.bin": "22"]), to: Self.title).first)
        #expect(second.id == first.id)
        #expect(second.parts != first.parts)
        #expect(await rig.workshop.items(for: Self.title).count == 1)
        try await rig.workshop.remove(first.id)
        #expect(await rig.workshop.items(for: nil).isEmpty)
    }

    @Test("the game files of the mods the play choice names are laid over the game, in its order")
    func overlaysFollowTheChoice() async throws {
        let rig = try await Rig()
        defer { rig.finish() }
        let night = try #require(try await rig.workshop.add(from: try rig.picked("Night", ["romfs/a.bin": "1", "exefs/\(Self.build.rawValue).ips": "PATCH"]), to: Self.title).first)
        let music = try #require(try await rig.workshop.add(from: try rig.picked("Music", ["romfs/b.bin": "2"]), to: Self.title).first)
        #expect(try await rig.workshop.overlays(for: Self.title, build: Self.build).isEmpty)
        try await rig.library.add(HostGame(title: Self.title, name: "Lantern Valley", base: "base", versions: []), from: "host")
        let mods = try await rig.workshop.modSet([music.id, night.id], for: Self.title, build: Self.build)
        try await rig.library.choose(PlayChoice(title: Self.title, host: "host", base: "base", mods: mods, chosen: Date()))
        let overlays = try await rig.workshop.overlays(for: Self.title, build: Self.build)
        #expect(overlays.map(\.entry) == [music.id, night.id])
        #expect(overlays.allSatisfy { $0.role == .gameFiles && $0.location.lastPathComponent == "romfs" })
        #expect(try await rig.workshop.overlays(for: Self.title, build: "0000000000000000").map(\.entry) == [music.id])
    }
}
