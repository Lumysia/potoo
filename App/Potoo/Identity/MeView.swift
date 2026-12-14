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
                            Text("\(player.name) stays on this device as a local player, and their saves here stop syncing. The identity, its friends and its other devices aren’t affected.")
                        }
                }
            }
        } else {
            Section {
                Button("Set Up Online Identity") { identity.begin() }
            } header: {
                Text("Online Identity")
            } footer: {
                Text("Friends, rooms, build hosts and iCloud saves need an online identity. Without one, this player’s games and saves stay on this device.")
            }
        }
    }
}

private struct PlayerHeader: View {
    let player: Player
    let edit: () -> Void

    var body: some View {
        Section {
            Button(action: edit) {
                HStack(spacing: 16) {
                    PlayerAvatarView(avatar: player.avatar, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: player.name)
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                        Text(player.isOnline ? "Plays online" : "Plays on this device only")
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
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

    var body: some View {
        Section {
            ForEach(players.players.filter { $0.id != active.id }) { player in
                AsyncButton {
                    await players.choose(player.id)
                } label: {
                    HStack(spacing: 12) {
                        PlayerAvatarView(avatar: player.avatar, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: player.name)
                                .foregroundStyle(.primary)
                            Text(player.isOnline ? "Plays online" : "Plays on this device only")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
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
        } footer: {
            Text("Each player has their own saves, games and settings, and can have their own online identity.")
        }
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
