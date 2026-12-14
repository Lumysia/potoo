import ImageIO
import PotooAppModel
import PotooInterface
import SwiftUI

/// A player's picture: their photo, or their animal on their colour, round in the app and
/// square edge to edge where something else crops it, as a game does. A photo that isn't on
/// this device yet is fetched, and the animal shows until it arrives.
struct PlayerAvatarView: View {
    let avatar: PlayerAvatar
    var size: CGFloat = 32
    var square = false
    @Environment(Pictures.self) private var pictures: Pictures?

    var body: some View {
        Group {
            if let photo {
                Image(decorative: photo, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                background
                    .overlay {
                        Image(systemName: symbol)
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(.white)
                            .padding(size * 0.24)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(square ? AnyShape(Rectangle()) : AnyShape(Circle()))
        .task(id: avatar.photo) {
            if let photo = avatar.photo { pictures?.fetch(photo) }
        }
        .accessibilityHidden(true)
    }

    private var photo: CGImage? {
        avatar.photo.flatMap { PhotoImages.image(of: $0, in: pictures) }
    }

    @ViewBuilder private var background: some View {
        if square {
            Rectangle().fill(color.gradient)
        } else {
            Circle().fill(color.gradient)
        }
    }

    private var symbol: String {
        PlayerAvatar.animals.contains(avatar.animal) ? "\(avatar.animal).fill" : "person.fill"
    }

    private var color: Color {
        Self.colors[avatar.color] ?? .gray
    }

    /// The round picture as a flat image, for places that draw only images, such as a menu.
    static func image(of avatar: PlayerAvatar, size: CGFloat, scale: CGFloat, pictures: Pictures?) -> Image {
        let renderer = ImageRenderer(content: PlayerAvatarView(avatar: avatar, size: size).environment(pictures))
        renderer.scale = scale
        guard let picture = renderer.cgImage else { return Image(systemName: "person.crop.circle.fill") }
        return Image(decorative: picture, scale: scale).renderingMode(.original)
    }

    static let colors: [String: Color] = [
        "blue": .blue, "orange": .orange, "green": .green, "pink": .pink, "purple": .purple,
        "teal": .teal, "red": .red, "yellow": .yellow, "indigo": .indigo, "mint": .mint,
    ]
}

/// The decoded photos, so a list of avatars doesn't decode a JPEG for each row each time it
/// draws. A photo's digest names its bytes for good, so an entry never goes stale.
@MainActor
enum PhotoImages {
    private static let decoded = NSCache<NSString, CGImage>()

    static func image(of photo: PlayerPhoto, in pictures: Pictures?) -> CGImage? {
        let key = photo.digest.rawValue as NSString
        if let image = decoded.object(forKey: key) { return image }
        guard let jpeg = pictures?.jpeg(of: photo), let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        decoded.setObject(image, forKey: key)
        return image
    }
}
