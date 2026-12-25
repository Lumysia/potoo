import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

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
            Group {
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
            .listRowBackground(Rectangle().fill(Theme.glassRow))
        }
        .scrollContentBackground(.hidden)
        .background {
            PlayerAtmosphere(avatar: player.avatar)
                .ignoresSafeArea()
        }
        .navigationTitle("Me")
        .toolbar {
            ToolbarItem {
                #if os(macOS)
                Button("Settings", systemImage: "gearshape", action: showSettings)
                    .controllerFocus(isInBar: true, action: showSettings)
                    .neutralTint()
                #else
                PageLink(isInBar: true) {
                    SettingsHome(app: app)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                #endif
            }
        }
        .pageLinks()
        .presentsSheet(item: $editing) { player in
            if let players { PlayerEditor(players: players, editing: player) }
        }
        .presentsSheet(isPresented: $isAdding) {
            if let players { PlayerEditor(players: players, editing: nil) }
        }
        .question(isPresented: $isConfirmingSignOut) {
            ChoiceList(id: "sign-out", title: Text("Sign Out on This Device?"), message: Text("\(player.name) stays here as a local player, and saves on this device stop syncing."), choices: [
                Choice(id: "sign-out", title: Text("Sign Out"), role: .destructive) { Task { await players?.signOut() } },
            ], startsOnCancel: true)
        }
    }

    #if os(macOS)
    private func showSettings() {
        dismiss()
        openSettings()
    }
    #endif

    @ViewBuilder
    private var onlineIdentity: some View {
        if let burrow = identity.burrow {
            Section("Online Identity") {
                FriendCodeRows(title: "Friend Code", friends: burrow.friends)
                PageLink {
                    DevicesView(model: app.devices(on: burrow))
                } label: {
                    LabeledContent("Devices and Hosts", value: burrow.identity.devices.all.count.formatted())
                }
                if players != nil {
                    Button("Sign Out on This Device", role: .destructive) { isConfirmingSignOut = true }
                        .controllerFocus { isConfirmingSignOut = true }
                }
            }
        } else {
            Section {
                Button("Set Up Online Identity") { identity.begin() }
                    .controllerFocus { identity.begin() }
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

    var body: some View {
        Section {
            VStack(spacing: 8) {
                PlayerAvatarView(avatar: player.avatar, size: 96)
                Text(verbatim: player.name)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text(player.isOnline ? "Plays online" : "Plays on this device only")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Edit", action: edit)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controllerFocus(shape: .capsule, action: edit)
                    .accessibilityLabel(Text("Edit Picture and Name"))
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }
}

private struct PlayerAtmosphere: View {
    let avatar: PlayerAvatar

    var body: some View {
        Rectangle()
            .fill(PlayerAvatarView.color(named: avatar.color).gradient)
            .overlay { Rectangle().fill(Theme.pageAtmosphere) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                .controllerFocus()
                .rowActions(title: Text(verbatim: player.name), [
                    Choice(id: "edit", title: Text("Edit Player…"), systemImage: "pencil") { editing = player },
                ])
                .accessibilityAction(named: Text("Edit Player")) { editing = player }
            }
            Button("Add Player…", systemImage: "person.badge.plus") { isAdding = true }
                .controllerFocus { isAdding = true }
                .disabled(players.players.count >= Player.limit)
            Toggle("Ask Who’s Playing When Potoo Opens", isOn: Binding(get: { players.asksAtLaunch }, set: { asks in Task { await players.setAsksAtLaunch(asks) } }))
        } header: {
            Text("Players on This Device")
        }
    }
}

private struct PlayerRowLayout<Content: View>: View {
    let stacked: Bool
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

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
        SettingsForm {
            PageLink("Game Defaults") { SettingsView(model: app.settings(for: nil)) }
            PageLink("Appearance") { AppearanceView(model: app.appearance) }
            PageLink("Notifications") { NotificationsView(model: app.notifications()) }
            if let amiibo = app.amiibo() {
                PageLink("amiibo") { AmiiboView(model: amiibo) }
            }
            if let console = app.systemFiles() {
                PageLink("Console Files") { ConsoleFilesView(model: console) }
            }
            if let signing = app.gameSigning {
                PageLink("Game Signing") { GameSigningView(model: signing) }
            }
            if let burrow = app.identity.burrow {
                PageLink("Network") { NetworkView(model: app.network(on: burrow)) }
            }
        }
        .navigationTitle("Settings")
    }
}
