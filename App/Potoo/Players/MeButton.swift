import PotooAppModel
import PotooInterface
import SwiftUI

private struct MeButton: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?

    #if os(macOS)
    private static let size: CGFloat = 24
    #else
    private static let size: CGFloat = 32
    #endif
    private static let symbolWidth: CGFloat = 24

    var body: some View {
        if let active = players?.active {
            Button(action: open) {
                PlayerAvatarView(avatar: active.avatar, size: Self.size)
                    .frame(width: Self.symbolWidth)
            }
            .controllerFocus(isInBar: true, shape: .circle, action: open)
            .accessibilityLabel(Text("Me: \(active.name)"))
            .accessibilityHint(Text("Shows your player, online identity and the other players."))
        }
    }

    private func open() {
        app.open(.me)
    }
}

extension View {
    func meButton(_ isShown: Bool = true) -> some View {
        modifier(MeToolbar(isShown: isShown))
    }

    func tabRootTitle() -> some View {
        #if os(iOS)
        toolbarTitleDisplayMode(.inlineLarge)
        #else
        self
        #endif
    }

    func toolbarWithMeButton(@ToolbarContentBuilder items: () -> some ToolbarContent) -> some View {
        #if os(macOS)
        meButton().toolbar(content: items)
        #else
        toolbar(content: items).meButton()
        #endif
    }

    /// Only the presentation in front asks, since a question under a sheet waits unseen.
    func playerSwitching(_ players: PlayersModel, isInFront: Bool = true) -> some View {
        modifier(PlayerSwitching(players: players, isInFront: isInFront))
    }
}

private struct MeToolbar: ViewModifier {
    let isShown: Bool
    @Environment(\.sheetOrigins) private var origins
    @Environment(\.tabSection) private var section

    func body(content: Content) -> some View {
        content.toolbar {
            if isShown {
                ToolbarItem(placement: .meButton) { MeButton() }
                    .sheetOrigin(section.map(SheetOrigin.me), in: origins)
            }
        }
        .roomPill(isShown)
    }
}

private struct PlayerSwitching: ViewModifier {
    @Bindable var players: PlayersModel
    let isInFront: Bool

    func body(content: Content) -> some View {
        content
            .question(isInFront ? players.awaitingRoomExit.map { leaving(to: $0) } : nil) { players.awaitingRoomExit = nil }
            .failureAlert(Binding(get: { isInFront ? players.failure : nil }, set: { players.failure = $0 }))
    }
}

private extension PlayerSwitching {
    func leaving(to player: Player) -> ChoiceList {
        ChoiceList(id: "leave-\(player.id)", title: Text("Leave the Room?"), message: Text("A room you host closes for everyone."), choices: [
            Choice(id: "leave", title: Text("Leave and Switch to \(player.name)"), role: .destructive) {
                Task { await players.leaveRoomsAndSwitch(to: player.id) }
            },
        ], startsOnCancel: true)
    }
}

private extension ToolbarItemPlacement {
    static var meButton: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .topBarTrailing
        #endif
    }
}
