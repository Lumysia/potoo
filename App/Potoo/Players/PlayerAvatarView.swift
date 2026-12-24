import ImageIO
import PotooAppModel
import PotooInterface
import SwiftUI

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
                            .foregroundStyle(Self.ink(named: avatar.color))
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
        PlayerAvatar.animals.contains(avatar.animal) || avatar.animal == PlayerAvatar.group ? "\(avatar.animal).fill" : "person.fill"
    }

    private var color: Color {
        Self.color(named: avatar.color)
    }

    nonisolated static func color(named name: String) -> Color {
        colors[name] ?? Theme.placeholder
    }

    nonisolated static func ink(named name: String) -> Color {
        inks[name] ?? Theme.onFill
    }

    nonisolated static let colors: [String: Color] = Dictionary(uniqueKeysWithValues: PlayerAvatar.colors.map { ($0, Color("Player\($0.capitalized)")) })

    nonisolated static let inks: [String: Color] = Dictionary(uniqueKeysWithValues: PlayerAvatar.colors.map { ($0, Color("Player\($0.capitalized)Ink")) })
}

/// A photo's digest names its bytes for good, so an entry never goes stale.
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
