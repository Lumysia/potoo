import ImageIO
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

/// Draws a player's picture exactly as the app shows it, for games: square, edge to edge, JPEG.
struct PlayerPictureRenderer: PlayerPictures {
    static let quality = 0.9

    func jpeg(of avatar: PlayerAvatar, side: Int) async -> Data? {
        await MainActor.run {
            let renderer = ImageRenderer(content: PlayerAvatarView(avatar: avatar, size: CGFloat(side), square: true))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: Self.quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return data as Data
        }
    }
}
