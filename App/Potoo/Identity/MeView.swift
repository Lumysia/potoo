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
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    #endif

    private var player: Player {
        players?.players.first { $0.id == identity.player.id } ?? identity.player
    }

    var body: some View {
        SettingsForm {
            PlayerHeader(player: player) { editing = player }
            if let burrow = identity.burrow, players != nil {
                Section {
                    PersonActivityLink(person: burrow.identity.me, model: app.moments(on: burrow))
                }
            }
            onlineIdentity
            if let players {
                PlayersSection(players: players, active: player, editing: $editing, isAdding: $isAdding)
            }
        }
        .navigationTitle("Me")
        .toolbar {
            ToolbarItem {
                #if os(macOS)
                Button("Settings", systemImage: "gearshape") {
                    dismiss()
                    openSettings()
                }
                #else
                NavigationLink {
                    SettingsHome(app: app)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                #endif
            }
        }
        .sheet(item: $editing) { player in
            if let players { PlayerEditor(players: players, editing: player).inputLayer() }
        }
        .sheet(isPresented: $isAdding) {
            if let players { PlayerEditor(players: players, editing: nil).inputLayer() }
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

/// The player's own picture, large and centred as Apple's account pages show it; it opens the
/// editor for their picture and name.
private struct PlayerHeader: View {
    let player: Player
    let edit: () -> Void

    var body: some View {
        Section {
            VStack(spacing: 8) {
                Button(action: edit) {
                    PlayerAvatarView(avatar: player.avatar, size: 96)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "pencil")
                                .font(.subheadline.weight(.semibold))
                                .padding(8)
                                .glassEffect(.regular.interactive(), in: .circle)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Edit Picture and Name"))
                Text(verbatim: player.name)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text(player.isOnline ? "Plays online" : "Plays on this device only")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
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
                .rowActions {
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

/// Me over whatever section is shown, as the player's picture in the toolbar opens it. It is
/// the presentation in front while it shows, so it asks what a switch between players asks.
struct MeSheet: View {
    let identity: IdentityModel
    @Environment(PlayersModel.self) private var players: PlayersModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let players {
            page.playerSwitching(players)
        } else {
            page
        }
    }

    private var page: some View {
        NavigationStack {
            MeView(identity: identity)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .defaultButton { dismiss() }
                    }
                }
        }
        .identitySheet(identity)
    }
}

struct SettingsHome: View {
    let app: AppModel

    var body: some View {
        List {
            NavigationLink("Game Defaults") { SettingsView(model: app.settings(for: nil)) }
            NavigationLink("Appearance") { AppearanceView(model: app.appearance) }
            if let amiibo = app.amiibo() {
                NavigationLink("amiibo") { AmiiboView(model: amiibo) }
            }
            if let console = app.systemFiles() {
                NavigationLink("Console Files") { ConsoleFilesView(model: console) }
            }
            if let burrow = app.identity.burrow {
                NavigationLink("Network") { NetworkView(model: app.network(on: burrow)) }
            }
        }
        .navigationTitle("Settings")
    }
}
