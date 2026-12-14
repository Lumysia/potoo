import PotooAppModel
import PotooInterface
import SwiftUI
import class BurrowCore.Burrow

/// The player who plays now, their online identity, and the device's other players.
struct MeView: View {
    let identity: IdentityModel
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?
    @State private var editing: Player?
    @State private var isAdding = false
    @State private var isConfirmingSignOut = false

    private var player: Player {
        players?.players.first { $0.id == identity.player.id } ?? identity.player
    }

    var body: some View {
        Form {
            PlayerHeader(player: player) { editing = player }
            onlineIdentity
            if let players {
                PlayersSection(players: players, active: player, editing: $editing, isAdding: $isAdding)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Me")
        #if !os(macOS)
        .toolbar {
            ToolbarItem {
                NavigationLink {
                    SettingsHome(app: app)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        #endif
        .sheet(item: $editing) { player in
            if let players { PlayerEditor(players: players, editing: player) }
        }
        .sheet(isPresented: $isAdding) {
            if let players { PlayerEditor(players: players, editing: nil) }
        }
    }

    @ViewBuilder
    private var onlineIdentity: some View {
        if let burrow = identity.burrow {
            Section("Online Identity") {
                FriendCodeRow(title: "Friend Code", friends: burrow.friends)
                NavigationLink {
                    DevicesView(model: app.devices(on: burrow))
                } label: {
                    LabeledContent("Devices and Hosts", value: burrow.identity.devices.all.count.formatted())
                }
                if let players {
                    Button("Sign Out on This Device", role: .destructive) { isConfirmingSignOut = true }
                        .confirmationDialog("Sign Out on This Device?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
                            AsyncButton("Sign Out", role: .destructive) { await players.signOut() }
                        } message: {
                            Text("\(player.name) stays here as a local player, and saves on this device stop syncing.")
                        }
                }
            }
        } else {
            Section {
                Button("Set Up Online Identity") { identity.begin() }
            } header: {
                Text("Online Identity")
            } footer: {
                Text("For friends, rooms and iCloud saves.")
            }
        }
    }
}

private struct PlayerHeader: View {
    let player: Player
    let edit: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Section {
            Button(action: edit) {
                PlayerRowLayout(stacked: textSize.isAccessibilitySize, spacing: 16) {
                    PlayerAvatarView(avatar: player.avatar, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: player.name)
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                        Text(player.isOnline ? "Plays online" : "Plays on this device only")
                            .foregroundStyle(.secondary)
                    }
                    if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text("Edit")
                        .foregroundStyle(.tint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Changes this player’s name and picture."))
        }
    }
}

private struct PlayersSection: View {
    let players: PlayersModel
    let active: Player
    @Binding var editing: Player?
    @Binding var isAdding: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Section {
            ForEach(players.players.filter { $0.id != active.id }) { player in
                AsyncButton {
                    await players.choose(player.id)
                } label: {
                    PlayerRowLayout(stacked: textSize.isAccessibilitySize, spacing: 12) {
                        PlayerAvatarView(avatar: player.avatar, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: player.name)
                                .foregroundStyle(.primary)
                            Text(player.isOnline ? "Plays online" : "Plays on this device only")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Text("Switch")
                            .foregroundStyle(.tint)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Edit Player…", systemImage: "pencil") { editing = player }
                }
                .accessibilityAction(named: Text("Edit Player")) { editing = player }
            }
            Button("Add Player…", systemImage: "person.badge.plus") { isAdding = true }
                .disabled(players.players.count >= Player.limit)
            Toggle("Ask Who’s Playing When Potoo Opens", isOn: Binding(get: { players.asksAtLaunch }, set: { asks in Task { await players.setAsksAtLaunch(asks) } }))
        } header: {
            Text("Players on This Device")
        }
    }
}

/// A player's picture, name and action side by side, or one under another when text is too
/// large for a row.
private struct PlayerRowLayout<Content: View>: View {
    let stacked: Bool
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

struct SettingsHome: View {
    let app: AppModel

    var body: some View {
        List {
            NavigationLink("Game Defaults") { SettingsView(model: app.settings(for: nil)) }
            if let burrow = app.identity.burrow {
                NavigationLink("Network") { NetworkView(model: app.network(on: burrow)) }
            }
        }
        .navigationTitle("Settings")
    }
}
