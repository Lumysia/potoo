import PotooAppModel
import PotooInterface
import SwiftUI

struct DeviceAvatarView: View {
    let color: String?
    var size: CGFloat = 40
    @Environment(AppModel.self) private var app

    private var ring: CGFloat { max(2, size * 0.07) }

    var body: some View {
        PlayerAvatarView(avatar: app.services.player.avatar, size: size - 4 * ring)
            .padding(ring * 1.5)
            .overlay {
                Circle().strokeBorder(PlayerAvatarView.colors[color ?? ""].map(AnyShapeStyle.init) ?? AnyShapeStyle(.quaternary), lineWidth: ring)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
