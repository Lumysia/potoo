import Foundation
import ImageIO
import PotooAppModel
import UniformTypeIdentifiers

enum MediaDisplay {
    struct Copy {
        let url: URL
        let name: String
        let mediaType: String
        let bytes: Int64
    }

    /// A smaller copy of a still picture for showing, or nil when the picture is fine to send as it is.
    static func copy(of url: URL, named name: String, bytes: Int64) -> Copy? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) == 1 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let longest = max(properties?[kCGImagePropertyPixelWidth] as? Int ?? 0, properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard longest > MediaLimits.displayPixels || bytes > MediaLimits.displayWorthBytes else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: MediaLimits.displayPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let base = (name as NSString).deletingPathExtension
        for type in [UTType.heic, .jpeg] {
            guard let kind = type.preferredFilenameExtension, let mediaType = type.preferredMIMEType else { continue }
            let copyName = "\(base).\(kind)"
            let target = url.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString)-\(copyName)")
            guard let destination = CGImageDestinationCreateWithURL(target as CFURL, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: MediaLimits.displayQuality] as CFDictionary)
            if CGImageDestinationFinalize(destination), let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init), size > 0, size * 2 <= bytes {
                return Copy(url: target, name: copyName, mediaType: mediaType, bytes: size)
            }
            try? FileManager.default.removeItem(at: target)
        }
        return nil
    }
}
