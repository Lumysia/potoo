import PotooInterface
import SwiftUI

/// A player's picture: their animal on their colour, round in the app and square edge to edge
/// where something else crops it, as a game does.
struct PlayerAvatarView: View {
    let avatar: PlayerAvatar
    var size: CGFloat = 32
    var square = false

    var body: some View {
        background
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .padding(size * 0.24)
            }
            .accessibilityHidden(true)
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
    static func image(of avatar: PlayerAvatar, size: CGFloat, scale: CGFloat) -> Image {
        let renderer = ImageRenderer(content: PlayerAvatarView(avatar: avatar, size: size))
        renderer.scale = scale
        guard let picture = renderer.cgImage else { return Image(systemName: "person.crop.circle.fill") }
        return Image(decorative: picture, scale: scale).renderingMode(.original)
    }

    static let colors: [String: Color] = [
        "blue": .blue, "orange": .orange, "green": .green, "pink": .pink, "purple": .purple,
        "teal": .teal, "red": .red, "yellow": .yellow, "indigo": .indigo, "mint": .mint,
    ]
}
