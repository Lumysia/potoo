import PotooAppModel
import PotooInterface
import SwiftUI

/// The picture of who plays now at the trailing end of a section's toolbar, as Apple's Games
/// shows the account: the picture set in a circle of glass the size of the bar's other buttons.
/// It opens Me, where the player edits their picture and switches to another player.
private struct MeButton: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?

    #if os(macOS)
    private static let size: CGFloat = 36
    #else
    private static let size: CGFloat = 44
    #endif
    private static let rim: CGFloat = 3

    var body: some View {
        if let active = players?.active {
            Button {
                app.open(.me)
            } label: {
                PlayerAvatarView(avatar: active.avatar, size: Self.size - 2 * Self.rim)
                    .padding(Self.rim)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Me: \(active.name)"))
            .accessibilityHint(Text("Shows your player, online identity and the other players."))
        }
    }
}

extension View {
    /// Puts the player's picture, which opens Me, at the trailing end of this view's toolbar.
    /// A page that shares the screen with another one passes whether it is the one to carry it.
    func meButton(_ isShown: Bool = true) -> some View {
        modifier(MeToolbar(isShown: isShown))
    }

    /// Adds a section's own toolbar items and the player's picture, with the picture at the
    /// trailing end on every platform: the Mac lays out an outer view's items first, iPhone and
    /// iPad an inner view's.
    func toolbarWithMeButton(@ToolbarContentBuilder items: () -> some ToolbarContent) -> some View {
        #if os(macOS)
        meButton().toolbar(content: items)
        #else
        toolbar(content: items).meButton()
        #endif
    }

    /// What a switch between players asks or reports: leaving a room first, or why it can't.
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
                    .sharedBackgroundVisibility(.hidden)
                    .sheetOrigin(section.map(SheetOrigin.me), in: origins)
            }
        }
    }
}

private struct PlayerSwitching: ViewModifier {
    @Bindable var players: PlayersModel
    let isInFront: Bool

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Leave the Room?",
                isPresented: Binding(get: { isInFront && players.awaitingRoomExit != nil }, set: { if !$0 { players.awaitingRoomExit = nil } }),
                titleVisibility: .visible,
                presenting: players.awaitingRoomExit
            ) { player in
                Button("Leave and Switch to \(player.name)", role: .destructive) {
                    Task { await players.leaveRoomsAndSwitch(to: player.id) }
                }
            } message: { _ in
                Text("A room you host closes for everyone.")
            }
            .failureAlert(Binding(get: { isInFront ? players.failure : nil }, set: { players.failure = $0 }))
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
