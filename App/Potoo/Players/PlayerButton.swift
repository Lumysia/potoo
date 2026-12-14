import PotooAppModel
import PotooInterface
import SwiftUI

/// The round picture of who plays now, in the toolbar like a console's user icon: it opens a
/// menu of the device's players, each with their picture, to switch to, and adds a new one.
struct PlayerButton: View {
    @Environment(PlayersModel.self) private var players: PlayersModel?
    @Environment(\.displayScale) private var displayScale
    @State private var isAdding = false

    private static let menuPictureSize: CGFloat = 28

    var body: some View {
        if let players, let active = players.active {
            Menu {
                Picker(selection: Binding(get: { active.id }, set: { id in Task { await players.choose(id) } })) {
                    ForEach(players.players) { player in
                        Label {
                            Text(verbatim: player.name)
                        } icon: {
                            PlayerAvatarView.image(of: player.avatar, size: Self.menuPictureSize, scale: displayScale)
                        }
                        .tag(player.id)
                    }
                } label: {
                    Text("Players")
                }
                .pickerStyle(.inline)
                Button("Add Player…", systemImage: "person.badge.plus") { isAdding = true }
                    .disabled(players.players.count >= Player.limit)
            } label: {
                PlayerAvatarView(avatar: active.avatar, size: 30)
            }
            .menuIndicator(.hidden)
            .accessibilityLabel(Text("Player: \(active.name)"))
            .accessibilityHint(Text("Switches to another player."))
            .sheet(isPresented: $isAdding) {
                PlayerEditor(players: players, editing: nil)
            }
        }
    }
}

extension View {
    /// What a switch between players asks or reports: leaving a room first, or why it can't.
    func playerSwitching(_ players: PlayersModel) -> some View {
        modifier(PlayerSwitching(players: players))
    }
}

private struct PlayerSwitching: ViewModifier {
    @Bindable var players: PlayersModel

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Leave the Room?",
                isPresented: Binding(get: { players.awaitingRoomExit != nil }, set: { if !$0 { players.awaitingRoomExit = nil } }),
                titleVisibility: .visible,
                presenting: players.awaitingRoomExit
            ) { player in
                Button("Leave and Switch to \(player.name)", role: .destructive) {
                    Task { await players.leaveRoomsAndSwitch() }
                }
            } message: { _ in
                Text("A room you host closes for everyone.")
            }
            .failureAlert($players.failure)
    }
}
