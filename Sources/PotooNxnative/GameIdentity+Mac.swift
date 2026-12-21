#if os(macOS)
import CoreGraphics
import CoreServices
import Foundation
import ImageIO
import PotooInterface
import UniformTypeIdentifiers

extension GameIdentity {
    func apply() throws(Reason) {
        guard FileManager.default.fileExists(atPath: infoPlist.path), !isNamed(try readInfo()) else { return }
        if let icon = try iconFile() { try? IconRenderer.reshape(icon) }
        _ = try writeNames()
        removeVolumeDetritus()
        try ExternalTool.run("/usr/bin/codesign", ["--force", "--sign", "-", "--preserve-metadata=identifier,entitlements,requirements,flags,runtime", app.path])
        removeVolumeDetritus()
        do {
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
        } catch {
            throw Reason(error)
        }
        LSRegisterURL(app as CFURL, true)
    }

    func removeVolumeDetritus() {
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for file in files where file.lastPathComponent.hasPrefix("._") || file.lastPathComponent == ".DS_Store" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func iconFile() throws(Reason) -> URL? {
        guard let name = try readInfo()["CFBundleIconFile"] as? String, !name.isEmpty else { return nil }
        let file = resources.appendingPathComponent(name.hasSuffix(".icns") ? name : "\(name).icns")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}

enum IconRenderer {
    static func reshape(_ icns: URL) throws(Reason) {
        guard let art = largestImage(in: icns), isFullBleed(art) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-icon-\(UUID().uuidString)", isDirectory: true)
        let iconset = folder.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        for (name, side) in IconGrid.iconset {
            try writePNG(render(art, side: side), to: iconset.appendingPathComponent(name))
        }
        let made = folder.appendingPathComponent("AppIcon.icns")
        try ExternalTool.run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", made.path])
        do {
            try Data(contentsOf: made).write(to: icns, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    static func largestImage(in file: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }.max { $0.width < $1.width }
    }

    static func isFullBleed(_ image: CGImage) -> Bool {
        let side = 100
        guard let context = canvas(side: side) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return false }
        let bytes = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.bytesPerRow * side))
        let rows = (0..<side).flatMap { row in bytes[(row * context.bytesPerRow)..<(row * context.bytesPerRow + side * 4)] }
        return IconGrid.isFullBleed(rgba: rows, side: side)
    }

    static func render(_ art: CGImage, side: Int) throws(Reason) -> CGImage {
        let grid = IconGrid(side: Double(side))
        guard let context = canvas(side: side) else { throw Reason.unexpected.with(["phase": "icon canvas"]) }
        let tile = CGMutablePath()
        tile.addLines(between: grid.outline.map { CGPoint(x: $0.x, y: $0.y) })
        tile.closeSubpath()
        context.interpolationQuality = .high
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -grid.shadowOffset), blur: grid.shadowBlur, color: CGColor(gray: 0, alpha: IconGrid.shadowOpacity))
        context.addPath(tile)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillPath()
        context.restoreGState()
        context.addPath(tile)
        context.clip()
        let place = grid.fill(width: Double(art.width), height: Double(art.height))
        context.draw(art, in: CGRect(x: place.x, y: place.y, width: place.width, height: place.height))
        guard let image = context.makeImage() else { throw Reason.unexpected.with(["phase": "icon image"]) }
        return image
    }

    static func canvas(side: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func writePNG(_ image: CGImage, to file: URL) throws(Reason) {
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Reason.unexpected.with(["phase": "icon png"]) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Reason.unexpected.with(["phase": "icon png"]) }
    }
}

enum ExternalTool {
    static func run(_ path: String, _ arguments: [String]) throws(Reason) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw Reason(error)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Reason.unexpected.with(["tool": URL(fileURLWithPath: path).lastPathComponent, "exit": "\(process.terminationStatus)"]) }
    }
}
#endif
