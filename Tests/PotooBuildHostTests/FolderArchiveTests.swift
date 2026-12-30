import Foundation
import PotooBuildHost
import PotooInterface
import PotooParts
import Testing

struct FolderArchiveTests {
    @Test func equalFoldersGiveEqualArchivesThatTarReads() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var archives: [Data] = []
        for copy in ["one", "two"] {
            let folder = root.appending(path: copy).appending(path: "Game.framework")
            let deep = folder.appending(path: "dm/" + String(repeating: "nested-folder/", count: 8))
            try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
            try Data("binary".utf8).write(to: folder.appending(path: "Game"))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "Game").path)
            try Data("table".utf8).write(to: deep.appending(path: "main.tsv"))
            try Data("é".utf8).write(to: folder.appending(path: "dm/naïve.json"))
            if copy == "two" {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: folder.appending(path: "Game").path)
            }
            let archive = root.appending(path: "\(copy).tar")
            try FolderArchive.write(folder, to: archive)
            archives.append(try Data(contentsOf: archive))
        }
        #expect(archives[0] == archives[1])
        #expect(archives[0].count % 512 == 0)

        let listing = try run("/usr/bin/tar", ["-tvf", root.appending(path: "one.tar").path])
        #expect(listing.contains("nested-folder/main.tsv"))
        #expect(listing.contains("rwxr-xr-x"))
        let extracted = root.appending(path: "extracted")
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        _ = try run("/usr/bin/tar", ["-xf", root.appending(path: "one.tar").path, "-C", extracted.path])
        let table = extracted.appending(path: "dm/" + String(repeating: "nested-folder/", count: 8) + "main.tsv")
        #expect(try String(contentsOf: table, encoding: .utf8) == "table")
        #expect(try String(contentsOf: extracted.appending(path: "dm/naïve.json"), encoding: .utf8) == "é")
    }

    @Test func aLinkInsideTheFolderIsKeptAndOneLeadingOutIsRefused() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Game.app"), extracted = root.appending(path: "extracted")
        for made in [folder.appending(path: "Helpers/data"), folder.appending(path: "Resources/game"), extracted] {
            try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        }
        try Data("world".utf8).write(to: folder.appending(path: "Helpers/data/map"))
        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "Resources/game/data").path, withDestinationPath: "../../Helpers/data")
        try FolderArchive.write(folder, to: root.appending(path: "out.tar"))
        _ = try run("/usr/bin/tar", ["-xf", root.appending(path: "out.tar").path, "-C", extracted.path])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: extracted.appending(path: "Resources/game/data").path) == "../../Helpers/data")
        #expect(try String(contentsOf: extracted.appending(path: "Resources/game/data/map"), encoding: .utf8) == "world")

        try FileManager.default.createSymbolicLink(atPath: folder.appending(path: "Resources/out").path, withDestinationPath: "../../elsewhere")
        #expect(throws: Reason.self) { try FolderArchive.write(folder, to: root.appending(path: "out.tar")) }
    }

    @Test func aLinkMayClimbOnlyAtItsStartAndNotOutOfTheFolder() {
        #expect(InsideLink.isInside("name", from: "link"))
        #expect(InsideLink.isInside("../b/c", from: "a/link"))
        for out in ["../b", "/etc", "b/../c", "..", "", "../../b"] { #expect(!InsideLink.isInside(out, from: "link"), "\(out)") }
        #expect(!InsideLink.isInside("../../b", from: "a/link"))
    }

    @Test func aMissingFolderIsAnErrorNotAnEmptyArchive() {
        let root = FileManager.default.temporaryDirectory.appending(path: "archive-\(UUID().uuidString)")
        #expect(throws: Reason.self) { try FolderArchive.write(root.appending(path: "Missing.framework"), to: root.appending(path: "out.tar")) }
    }

    private func run(_ program: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: output, as: UTF8.self)
    }
}
