import Foundation
import PotooConsole
import PotooInterface
import PotooTestSupport
import PotooWorkshop
import Synchronization
import Testing
import ZIPFoundation

@Suite("Mods put into the folder by hand", .timeLimit(.minutes(1)))
struct HandPlacedTests {
    static let title: TitleID = "0100AAAA00010000"

    final class Rig: Sendable {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hand-placed-\(UUID().uuidString)", isDirectory: true)
        let workshop: WorkshopModule
        var mods: URL { root.appendingPathComponent("Mods/\(HandPlacedTests.title.rawValue)", isDirectory: true) }
        var trash: URL { root.appendingPathComponent("Trash", isDirectory: true) }

        init(hasTrash: Bool = true) throws {
            workshop = try Self.module(root, hasTrash: hasTrash)
            for folder in [mods, trash] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        }

        static func module(_ root: URL, hasTrash: Bool = true) throws -> WorkshopModule {
            let trash = root.appendingPathComponent("Trash", isDirectory: true)
            return WorkshopModule(folder: root.appendingPathComponent("Mods"), scratch: root.appendingPathComponent("scratch"), layouts: ByPlatform([(.nintendoSwitch, ConsoleMods())]), kinds: try Registry(WorkshopKind.standard), platform: .iOS, settling: .milliseconds(50)) { item in
                guard hasTrash else { throw Reason.unsupported }
                try FileManager.default.moveItem(at: item, to: trash.appendingPathComponent(item.lastPathComponent))
            }
        }

        func write(_ path: String, _ text: String, in folder: URL? = nil) throws {
            let file = (folder ?? mods).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }

        func archive(_ name: String, _ files: [String: String]) throws -> URL {
            let tree = root.appendingPathComponent("made/\(UUID().uuidString)", isDirectory: true)
            for (path, text) in files { try write(path, text, in: tree) }
            let archive = root.appendingPathComponent("made/\(name)")
            try FileManager.default.zipItem(at: tree, to: archive, shouldKeepParent: false)
            return archive
        }

        func items() async -> [String: Reason?] {
            await workshop.items(for: HandPlacedTests.title).reduce(into: [:]) { $0[$1.entry.name.resolved()] = .some($1.problem) }
        }

        func names(in folder: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        }

        func finish() { try? FileManager.default.removeItem(at: root) }
    }

    @Test("an archive, a single patch and a mod deep in a folder of its own name are added, and what they came in goes to the Trash")
    func takesIn() async throws {
        let rig = try Rig()
        defer { rig.finish() }
        try FileManager.default.moveItem(at: try rig.archive("Night.zip", ["romfs/a.bin": "1", "readme.txt": "hello"]), to: rig.mods.appendingPathComponent("Night.zip"))
        try rig.write("sixty.ips", "PATCH")
        try rig.write("Pack/atmosphere/contents/\(Self.title.rawValue)/romfs/b.bin", "2")
        try rig.write("Plain/romfs/c.bin", "3")
        try rig.write("notes.txt", "mine")
        await rig.workshop.look()
        #expect(await rig.items() == ["Night": nil, "sixty": nil, "Pack": nil, "Plain": nil])
        #expect(try rig.names(in: rig.trash) == ["Night.zip", "Pack", "sixty.ips"])
        #expect(try rig.names(in: rig.mods) == ["Night", "Pack", "Plain", "notes.txt", "sixty"].sorted())
    }

    @Test("without a Trash the original is kept under a hidden name and isn't added twice")
    func withoutTrash() async throws {
        let rig = try Rig(hasTrash: false)
        defer { rig.finish() }
        try rig.write("sixty.ips", "PATCH")
        await rig.workshop.look()
        #expect(await rig.items() == ["sixty": nil])
        let kept = try #require(try rig.names(in: rig.mods).first { $0.hasPrefix(".added-") })
        #expect(try rig.names(in: rig.mods.appendingPathComponent(kept)) == ["sixty.ips"])
    }

    @Test("an archive that can't be opened or is for another game stays where it is with its reason, and is added once it is whole")
    func refuses() async throws {
        let rig = try Rig()
        defer { rig.finish() }
        let whole = try Data(contentsOf: try rig.archive("Night.zip", ["romfs/a.bin": String(repeating: "star", count: 5000)]))
        let place = rig.mods.appendingPathComponent("Night.zip")
        try whole.prefix(whole.count / 2).write(to: place)
        try FileManager.default.moveItem(at: try rig.archive("Other.zip", ["atmosphere/contents/0100BBBB00020000/romfs/a.bin": "1"]), to: rig.mods.appendingPathComponent("Other.zip"))
        try rig.write("Old.rar", "Rar!")
        try rig.write("Else/atmosphere/contents/0100BBBB00020000/romfs/a.bin", "1")
        await rig.workshop.look()
        #expect(await rig.items() == ["Night.zip": .archiveDamaged.with(["error": "missingEndOfCentralDirectoryRecord"]), "Old.rar": .archiveUnreadable, "Other.zip": .modForAnotherGame.with(["mod": "Other"]), "Else": .modForAnotherGame.with(["mod": "Else"])])
        #expect(try rig.names(in: rig.trash).isEmpty)

        try whole.write(to: place)
        await rig.workshop.look()
        #expect(await rig.items().keys.sorted() == ["Else", "Night", "Old.rar", "Other.zip"])
        let other = try #require(await rig.workshop.items(for: Self.title).first { $0.entry.name.resolved() == "Other.zip" })
        try await rig.workshop.remove(other.id)
        #expect(await rig.items().keys.sorted() == ["Else", "Night", "Old.rar"])
    }

    @Test("an original left aside when the app was killed goes back and is added")
    func interrupted() async throws {
        let rig = try Rig()
        defer { rig.finish() }
        try rig.write(".taking-1/sixty.ips", "PATCH")
        await rig.workshop.look()
        #expect(await rig.items() == ["sixty": nil])
        #expect(try rig.names(in: rig.trash) == ["sixty.ips"])
    }

    @Test("a mod whose folder is replaced while the app is closed stays the same mod, and a renamed one keeps its id")
    func keepsItsIdentity() async throws {
        let rig = try Rig()
        defer { rig.finish() }
        try rig.write("Night/romfs/a.bin", "1")
        await rig.workshop.look()
        let first = try #require(await rig.workshop.items(for: Self.title).first)
        try FileManager.default.removeItem(at: rig.mods.appendingPathComponent("Night"))
        try rig.write("Night/romfs/a.bin", "22")
        let later = try Rig.module(rig.root)
        let second = try #require(await later.items(for: Self.title).first)
        #expect(second.id == first.id)
        #expect(second.entry.parts != first.entry.parts)

        await later.look()
        try FileManager.default.moveItem(at: rig.mods.appendingPathComponent("Night"), to: rig.mods.appendingPathComponent("Dusk"))
        try rig.write("Night/romfs/a.bin", "333")
        let items = await later.items(for: Self.title).reduce(into: [:]) { $0[$1.entry.name.resolved()] = $1.id }
        #expect(items["Dusk"] == first.id)
        #expect(items["Night"] != nil && items["Night"] != first.id)
    }

    @Test("files put in or replaced while the app runs are noticed by themselves")
    func noticesWhileRunning() async throws {
        let rig = try Rig()
        defer { rig.finish() }
        let following = Task { await rig.workshop.follow(PathWatch.changes(in: rig.root.appendingPathComponent("Mods"), depth: 3)) }
        defer { following.cancel() }
        let told = Mutex(0)
        let changes = rig.workshop.changes()
        let counting = Task { for await change in changes where change == .folder { told.withLock { $0 += 1 } } }
        defer { counting.cancel() }
        try await eventually { told.withLock { $0 } > 0 }
        try rig.write("sixty.ips", "PATCH")
        try await eventually { try rig.names(in: rig.trash) == ["sixty.ips"] }
        try rig.write("Night/romfs/a.bin", "1")
        try await eventually { await rig.items().keys.contains("Night") }
        try await Task.sleep(for: .milliseconds(400))
        let before = told.withLock { $0 }
        try rig.write("Night/romfs/a.bin", "a longer one")
        try await eventually { told.withLock { $0 } > before }
    }
}
