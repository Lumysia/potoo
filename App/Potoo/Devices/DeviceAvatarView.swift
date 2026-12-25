import PotooAppModel
import PotooInterface
import SwiftUI

struct DeviceAvatarView: View {
    let color: String?
    var size: CGFloat = 40
    @Environment(PlayersModel.self) private var players: PlayersModel?

    private var ring: CGFloat { max(2, size * 0.07) }

    var body: some View {
        Group {
            if let active = players?.active {
                PlayerAvatarView(avatar: active.avatar, size: size - 4 * ring)
            }
        }
            .padding(ring * 1.5)
            .overlay {
                Circle().strokeBorder(PlayerAvatarView.colors[color ?? ""].map(AnyShapeStyle.init) ?? AnyShapeStyle(.quaternary), lineWidth: ring)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
