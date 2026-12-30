import Foundation
import PotooInterface
import Testing
@testable import PotooPSP

struct PSPModsTests {
    @Test(arguments: [
        (["Spanish/readme.txt", "Spanish/Spanish 1.2.XDELTA"], ["disc"]),
        (["Spanish/a.ppf", "Spanish/PSP/a.png"], ["disc", "textures.ini"]),
        (["Spanish/a.ppf", "Spanish/b.ppf"], []),
    ] as [([String], Set<String>)]) func aPatchForTheDiscIsAModOfItsOwn(files: [String], replaces: Set<String>) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "psp-mods-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for file in files {
            let place = root.appending(path: file)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("a".utf8).write(to: place)
        }
        let found = PSPMods().mods(in: root)
        #expect(found.map(\.name) == (replaces.isEmpty ? [] : ["Spanish"]))
        #expect(found.flatMap { PSPMods().contents(of: $0.folder).parts }.map(\.replaces) == (replaces.isEmpty ? [] : [replaces]))
    }

    @Test(arguments: [
        (["Night Sky/PSP/TEXTURES/ULUS-10041/textures.ini"], ["Night Sky"], ["PSP-ULUS10041"]),
        (["Night Sky/textures.ini"], ["Night Sky"], [nil]),
        (["Night Sky/ULUS10041/ui/a.png", "Night Sky/readme.txt"], ["Night Sky"], ["PSP-ULUS10041"]),
        (["Night Sky/ui/a.png"], [], []),
    ] as [([String], [String], [TitleID?])]) func aPackIsFoundWhereverItLies(files: [String], names: [String], titles: [TitleID?]) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "psp-mods-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for file in files {
            let place = root.appending(path: file)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("a".utf8).write(to: place)
        }
        let found = PSPMods().mods(in: root.appending(path: "Night Sky"))
        #expect(found.map(\.name) == names)
        #expect(found.map(\.title) == titles)
        for mod in found {
            #expect(PSPMods().contents(of: mod.folder).parts == [ModContents.Part(kind: .resourceMod, locations: [mod.folder], replaces: ["textures.ini"])])
        }
    }
}
