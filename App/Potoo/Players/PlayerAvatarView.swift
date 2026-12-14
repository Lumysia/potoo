import PotooInterface
import SwiftUI

/// A player's round picture: their animal on their colour.
struct PlayerAvatarView: View {
    let avatar: PlayerAvatar
    var size: CGFloat = 32

    var body: some View {
        Circle()
            .fill(color.gradient)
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

    private var symbol: String {
        PlayerAvatar.animals.contains(avatar.animal) ? "\(avatar.animal).fill" : "person.fill"
    }

    private var color: Color {
        Self.colors[avatar.color] ?? .gray
    }

    static let colors: [String: Color] = [
        "blue": .blue, "orange": .orange, "green": .green, "pink": .pink, "purple": .purple,
        "teal": .teal, "red": .red, "yellow": .yellow, "indigo": .indigo, "mint": .mint,
    ]
}
