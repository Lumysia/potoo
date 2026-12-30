import AVFoundation
import ImageIO
import PotooAppModel
import PotooBell
import UniformTypeIdentifiers

nonisolated enum MediaPreview {
    @concurrent static func make(from url: URL, kind: MediaKind) async -> Data? {
        let source: CGImage? = switch kind {
        case .image: still(at: url)
        case .video: await frame(of: url)
        case .other: nil
        }
        guard let source else { return nil }
        return jpeg(source, within: MediaLimits.previewBytes)
    }

    private static func still(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: MediaLimits.previewPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func frame(of url: URL) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        let edge = CGFloat(MediaLimits.previewPixels)
        generator.maximumSize = CGSize(width: edge, height: edge)
        return try? await generator.image(at: .zero).image
    }

    private static func jpeg(_ image: CGImage, within limit: Int) -> Data? {
        var current = image
        for edge in stride(from: MediaLimits.previewPixels, through: 48, by: -24) {
            if max(current.width, current.height) > edge, let smaller = scaled(image, toFit: edge) { current = smaller }
            for quality in [0.65, 0.5, 0.35] {
                if let data = encoded(current, quality: quality), data.count <= limit { return data }
            }
        }
        return nil
    }

    private static func encoded(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func scaled(_ image: CGImage, toFit edge: Int) -> CGImage? {
        let ratio = Double(edge) / Double(max(image.width, image.height))
        let width = max(1, Int(Double(image.width) * ratio)), height = max(1, Int(Double(image.height) * ratio))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
