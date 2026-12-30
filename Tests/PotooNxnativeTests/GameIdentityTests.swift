import Foundation
import PotooInterface
import Testing
import ZIPFoundation
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct GameIdentityTests {
    private func entries(_ titles: [String: String], count: Int) -> Data {
        var bytes = Data(count: count * ControlTitles.entrySize)
        for (index, language) in ControlLanguages.all.prefix(count).enumerated() {
            guard let title = titles[language.tag] else { continue }
            let start = index * ControlTitles.entrySize
            bytes.replaceSubrange(start..<(start + title.utf8.count), with: Array(title.utf8))
        }
        return bytes
    }

    private func control(area: Data, format: UInt8) -> Data {
        var bytes = area + Data(count: 0x4000 - area.count)
        bytes[ControlTitles.formatOffset] = format
        return bytes
    }

    private func control(_ titles: [String: String]) -> Data {
        control(area: entries(titles, count: 16), format: 0)
    }

    private func compressed(_ entries: Data) throws -> Data {
        var deflated = Data()
        _ = try Data.compress(size: Int64(entries.count), bufferSize: 0x10000) { position, size in
            entries.subdata(in: Int(position)..<(Int(position) + size))
        } consumer: { deflated += $0 }
        return control(area: Data([UInt8(deflated.count & 0xff), UInt8(deflated.count >> 8)]) + deflated, format: 1)
    }

    private func app(info: [String: Any], control: Data?) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-identity-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("Game.app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        if let control { try control.write(to: resources.appendingPathComponent("control.nacp")) }
        return app
    }

    private func dictionary(at file: URL) throws -> [String: Any] {
        try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
    }

    @Test func controlDataNamesTheGameInEachLanguageItHas() {
        let titles = ControlTitles.read(control(["en-US": "Lantern Valley", "zh-Hans": "灯笼谷", "ja": "  "]))
        #expect(titles.map(\.tag) == ["en-US", "zh-Hans"])
        #expect(titles.map(\.title) == ["Lantern Valley", "灯笼谷"])
        #expect(ControlTitles.read(Data(count: 0x100)).isEmpty)
    }

    @Test func compressedControlDataNamesTheGameInEveryLanguage() throws {
        let titles = ["en-US": "Lantern Valley", "zh-Hans": "灯笼谷", "pl": "Dolina Latarni", "th": "หุบเขาโคมไฟ"]
        let read = ControlTitles.read(try compressed(entries(titles, count: 32)))
        #expect(Dictionary(uniqueKeysWithValues: read.map { ($0.tag, $0.title) }) == titles)
    }

    @Test func unreadableTitlesNeverBecomeAName() throws {
        let whole = try compressed(entries(["en-US": "Lantern Valley"], count: 32))
        var truncated = whole
        truncated[0] = 8
        truncated[1] = 0
        var empty = whole
        empty[0] = 0
        empty[1] = 0
        var corrupt = whole
        corrupt[2] = 0xff
        var unknown = whole
        unknown[ControlTitles.formatOffset] = 2
        let notText = control(area: Data([0x4c, 0xff, 0xfe, 0x41]), format: 0)
        let short = try compressed(entries(["en-US": "Lantern Valley"], count: 16))
        let bomb = try compressed(Data(count: 0x100000))
        for control in [truncated, empty, corrupt, unknown, notText, short, bomb] {
            #expect(GameIdentity.titles(control: control, bundleName: "Lantern Valley") == ["en": "Lantern Valley"])
        }
    }

    @Test func namesThatDisagreeWithTheControlDataArePutRight() throws {
        let app = try app(info: ["CFBundleName": "Lantern Valley"], control: control(["en-US": "Wrong", "fr": "Faux"]))
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let identity = GameIdentity(app: app)
        #expect(try identity.writeNames())
        try compressed(entries(["en-US": "Lantern Valley", "zh-Hans": "灯笼谷"], count: 32)).write(to: identity.control)
        #expect(try identity.writeNames())
        #expect(identity.writtenStrings() == ["en": "Lantern Valley", "en-US": "Lantern Valley", "zh-Hans": "灯笼谷"].mapValues(GameIdentity.strings(title:)))
        #expect(!FileManager.default.fileExists(atPath: identity.localization("fr").deletingLastPathComponent().path))
        #expect(try identity.writeNames() == false)
        try Data("damaged".utf8).write(to: identity.localization("en"))
        #expect(try identity.writeNames())
        #expect(try identity.writeNames() == false)
    }

    @Test func languagesWithoutATitleFallBackToTheFirstOne() {
        #expect(GameIdentity.titles(control: control(["en-US": "Lantern Valley", "zh-Hans": "灯笼谷"]), bundleName: "x") == ["en": "Lantern Valley", "en-US": "Lantern Valley", "zh-Hans": "灯笼谷"])
        #expect(GameIdentity.titles(control: control(["ja": "ランタン谷"]), bundleName: "Lantern Valley") == ["en": "ランタン谷", "ja": "ランタン谷"])
        #expect(GameIdentity.titles(control: nil, bundleName: "Lantern Valley") == ["en": "Lantern Valley"])
        #expect(GameIdentity.titles(control: nil, bundleName: nil).isEmpty)
    }

    @Test func theAppKeepsItsFileNameAndShowsTheGamesTitles() throws {
        let app = try app(info: ["CFBundleName": "Lantern Valley", "CFBundleDisplayName": "Lantern Valley", "CFBundleExecutable": "nxnative", "DMTitleID": "0100000000010000"],
                          control: control(["en-US": "Lantern Valley", "zh-Hans": "灯笼谷"]))
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let identity = GameIdentity(app: app)
        #expect(try identity.writeNames())
        let info = try dictionary(at: identity.infoPlist)
        #expect(info["CFBundleDisplayName"] as? String == "Game")
        #expect(info["LSHasLocalizedDisplayName"] as? Bool == true)
        #expect(info["CFBundleDevelopmentRegion"] as? String == "en")
        #expect(info["CFBundleName"] as? String == "Lantern Valley")
        #expect(info["DMTitleID"] as? String == "0100000000010000")
        #expect(try dictionary(at: identity.localization("zh-Hans")) as? [String: String] == ["CFBundleDisplayName": "灯笼谷", "CFBundleName": "灯笼谷"])
        #expect(try dictionary(at: identity.localization("en"))["CFBundleDisplayName"] as? String == "Lantern Valley")
        #expect(try identity.writeNames() == false)
    }

    @Test func theTileSitsOnApplesGrid() {
        let grid = IconGrid(side: 1024)
        #expect(grid.tileOrigin == 100)
        #expect(grid.tileSide == 824)
        let outline = grid.outline
        #expect(outline.map(\.x).min()! >= 100 - 1e-9)
        #expect(outline.map(\.x).max()! <= 924 + 1e-9)
        #expect(abs(outline.map(\.y).min()! - 100) < 1e-9)
        #expect(abs(outline.map(\.y).max()! - 924) < 1e-9)
        let corner = outline.max { $0.x + $0.y < $1.x + $1.y }!
        let circularGap = 824 * 0.2237 * (1 - 0.5.squareRoot())
        #expect(abs((924 - corner.x) - circularGap) < 2)
        #expect(abs((924 - corner.y) - circularGap) < 2)
        #expect(IconGrid(side: 32).tileOrigin == 3)
        #expect(IconGrid(side: 32).shadowBlur == 1)
    }

    @Test func artFillsTheTileCentredAndCropped() {
        let grid = IconGrid(side: 1024)
        let square = grid.fill(width: 256, height: 256)
        #expect(square.x == 100 && square.y == 100 && square.width == 824 && square.height == 824)
        let portrait = grid.fill(width: 600, height: 900)
        #expect(portrait.width == 824)
        #expect(portrait.height == 1236)
        #expect(portrait.y == -106)
    }

    @Test func onlySquareArtIsReshaped() {
        let side = 100
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        #expect(IconGrid.isFullBleed(rgba: pixels, side: side))
        pixels[3] = 0
        #expect(!IconGrid.isFullBleed(rgba: pixels, side: side))
        #expect(IconGrid.iconset.map(\.side) == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024])
    }
}
