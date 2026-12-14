import PotooAppModel
import PotooInterface
import SwiftUI

/// The picture of who plays now at the trailing end of a section's toolbar, as Apple's Games and
/// App Store show the account: it opens Me, where the player edits their picture and switches
/// to another player.
private struct MeButton: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?

    var body: some View {
        if let active = players?.active {
            Button {
                app.open(.me)
            } label: {
                PlayerAvatarView(avatar: active.avatar, size: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Me: \(active.name)"))
            .accessibilityHint(Text("Shows your player, online identity and the other players."))
        }
    }
}

extension View {
    /// Puts the player's picture, which opens Me, at the trailing end of this view's toolbar.
    func meButton() -> some View {
        toolbar {
            ToolbarItem(placement: .meButton) { MeButton() }
                .sharedBackgroundVisibility(.hidden)
        }
    }

    /// What a switch between players asks or reports: leaving a room first, or why it can't.
    /// Only the presentation in front asks, since a question under a sheet waits unseen.
    func playerSwitching(_ players: PlayersModel, isInFront: Bool = true) -> some View {
        modifier(PlayerSwitching(players: players, isInFront: isInFront))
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
                    Task { await players.leaveRoomsAndSwitch() }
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
        .automatic
        #else
        .topBarTrailing
        #endif
    }
}
