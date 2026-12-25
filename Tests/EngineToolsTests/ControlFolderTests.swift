import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import Testing

struct ControlFolderTests {
    private func described(_ folder: URL) -> SourceDescription {
        var found = SourceDescription(title: "0100ABCD12340000", kind: .base, version: 0)
        ControlFolder(folder).describe(&found)
        return found
    }

    @Test func iconsAreKeyedByTheirLanguagesTagAndAMissingFolderMeansNoArtRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "control-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(described(folder).covers == nil)
        let title = folder.appending(path: "0100ABCD12340000")
        try FileManager.default.createDirectory(at: title, withIntermediateDirectories: true)
        for name in ["icon_AmericanEnglish.jpg", "icon_SimplifiedChinese.jpg", "icon_Klingon.jpg", "control.nacp"] {
            try Data(name.utf8).write(to: title.appending(path: name))
        }
        let covers = try #require(described(folder).covers)
        #expect(Set(covers.keys) == ["en-US", "zh-Hans"])
        #expect(covers["zh-Hans"]?.lastPathComponent == "icon_SimplifiedChinese.jpg")
    }

    @Test func theDisplayVersionIsReadFromTheControlDataAndAnEmptyFieldMeansNone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "control-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var nacp = Data(count: 0x4000)
        try nacp.write(to: folder.appending(path: "control.nacp"))
        #expect(described(folder).displayVersion == nil)
        nacp.replaceSubrange(0x3060..<0x3066, with: Data("1.2.0\u{0}".utf8))
        try nacp.write(to: folder.appending(path: "control.nacp"))
        #expect(described(folder).displayVersion == "1.2.0")
    }
}
