import ImageIO
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

/// Draws a player's picture exactly as the app shows it, for games: square, edge to edge, JPEG.
struct PlayerPictureRenderer: PlayerPictures {
    static let quality = 0.9

    func jpeg(of avatar: PlayerAvatar, side: Int) async -> Data? {
        await MainActor.run { Self.encode(ImageRenderer(content: PlayerAvatarView(avatar: avatar, size: CGFloat(side), square: true))) }
    }

    func ringed(_ jpeg: Data, ring: String) async -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let side = CGFloat(image.width)
        return await MainActor.run {
            let color = PlayerAvatarView.colors[ring] ?? .gray
            return Self.encode(ImageRenderer(content: Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: side, height: side)
                .overlay { Circle().strokeBorder(color, lineWidth: side * 0.07) }))
        }
    }

    @MainActor private static func encode<Content: View>(_ renderer: ImageRenderer<Content>) -> Data? {
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
