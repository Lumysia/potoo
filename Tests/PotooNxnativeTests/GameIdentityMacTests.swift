#if os(macOS)
import CoreGraphics
import EngineStandIns
import Foundation
import ImageIO
import PotooInterface
import PotooSigning
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct GameIdentityMacTests {
    private func squareIcon(in folder: URL) throws -> URL {
        let iconset = folder.appendingPathComponent("square.iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for (name, side) in IconGrid.iconset {
            let context = try #require(IconRenderer.canvas(side: side))
            context.setFillColor(CGColor(red: 0.8, green: 0.1, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            try IconRenderer.writePNG(try #require(context.makeImage()), to: iconset.appendingPathComponent(name))
        }
        let icns = folder.appendingPathComponent("AppIcon.icns")
        try ExternalTool.run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", icns.path])
        return icns
    }

    @Test func aPlacedAppGetsItsNamesAShapedIconAndAValidSignature() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-identity-mac-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Game.app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try ExternalTool.run("/usr/bin/lipo", ["/usr/bin/true", "-thin", "arm64e", "-output", macOS.appendingPathComponent("nxnative").path])
        try FileManager.default.copyItem(at: try squareIcon(in: root), to: resources.appendingPathComponent("AppIcon.icns"))
        let info: [String: Any] = ["CFBundleName": "Lantern Valley", "CFBundleDisplayName": "Lantern Valley", "CFBundleExecutable": "nxnative",
                                   "CFBundleIdentifier": "org.example.lantern", "CFBundlePackageType": "APPL", "CFBundleIconFile": "AppIcon"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        var nacp = [UInt8](repeating: 0, count: 0x4000)
        nacp.replaceSubrange(0..<14, with: Array("Lantern Valley".utf8))
        try Data(nacp).write(to: resources.appendingPathComponent("control.nacp"))
        try ExternalTool.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])

        let identity = GameIdentity(app: app)
        try identity.apply()
        try DeviceSigner.none.prepare(GameBundle(app))

        #expect(identity.isNamed(try identity.readInfo()))
        let icon = try #require(IconRenderer.largestImage(in: resources.appendingPathComponent("AppIcon.icns")))
        #expect(icon.width == 1024)
        #expect(!IconRenderer.isFullBleed(icon))
        try ExternalTool.run("/usr/bin/codesign", ["--verify", "--strict", app.path])
        let signed = try Data(contentsOf: resources.appendingPathComponent("AppIcon.icns"))
        try identity.apply()
        #expect(try Data(contentsOf: resources.appendingPathComponent("AppIcon.icns")) == signed)
    }
}
#endif
