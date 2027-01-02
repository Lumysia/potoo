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
    @State private var signingOut: Player?
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    #endif

    private var player: Player? {
        players?.active
    }

    var body: some View {
        SettingsForm {
            if let player {
                PlayerHeader(player: player) { editing = player }
            }
            if let burrow = identity.burrow, players != nil {
                Section {
                    PersonActivityLink(person: burrow.identity.me, model: app.moments(on: burrow))
                }
            }
            onlineIdentity
            if let players, let player {
                PlayersSection(players: players, active: player, editing: $editing, isAdding: $isAdding)
            }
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
        .recoveryPhrase(app.recoveryPhrase)
        .presentsSheet(item: $editing) { player in
            if let players { PlayerEditor(players: players, editing: player) }
        }
        .presentsSheet(isPresented: $isAdding) {
            if let players { PlayerEditor(players: players, editing: nil) }
        }
        .presentsSheet(item: Binding(get: { players?.joining }, set: { if $0 == nil, let joining = players?.joining, joining.canCancel { joining.cancel() } })) { joining in
            IdentitySheet(model: joining)
                .sheetSize()
        }
        .question($signingOut) { player in
            ChoiceList(id: "sign-out", title: Text("Sign Out on This Device?"), message: Text("\(player.name) stays here as a local player, and saves on this device stop syncing."), choices: [
                Choice(id: "sign-out", title: Text("Sign Out"), role: .destructive) { Task { await players?.signOut(for: OwnerPurpose.signOut) } },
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
                if app.recoveryPhrase.isOffered {
                    RecoveryPhraseButton(model: app.recoveryPhrase)
                }
                if let player {
                    Button("Sign Out on This Device", role: .destructive) { signingOut = player }
                        .controllerFocus { signingOut = player }
                }
            }
        } else if !identity.isSettled {
            IdentityOpeningRows(identity: identity)
        } else {
            Section {
                Button("Set Up Online Identity") { identity.begin() }
                    .controllerFocus { identity.begin() }
            } header: {
                Text("Online Identity")
            } footer: {
                Text("For friends, rooms and syncing saves.")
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
                }
                .buttonStyle(.wholeArea)
                .controllerFocus()
                .rowActions(title: Text(verbatim: player.name), [
                    Choice(id: "edit", title: Text("Edit Player…"), systemImage: "pencil") { editing = player },
                ])
                .accessibilityAction(named: Text("Edit Player")) { editing = player }
            }
            ChoicesMenu(list: additions) {
                Label("Add Player…", systemImage: "person.badge.plus")
            }
            .disabled(players.players.count >= Player.limit)
            Toggle("Ask Who’s Playing When Potoo Opens", isOn: Binding(get: { players.asksAtLaunch }, set: { asks in Task { await players.setAsksAtLaunch(asks) } }))
        } header: {
            Text("Players on This Device")
        }
    }

    private var additions: ChoiceList {
        ChoiceList(id: "add-player", title: Text("Add Player"), choices: [
            Choice(id: "local", title: Text("On This Device Only…"), systemImage: "person") { isAdding = true },
            Choice(id: "online", title: Text("With Online Identity…"), systemImage: "globe") { Task { await players.addOnline(fallbackName: unusedName) } },
        ])
    }

    private var unusedName: String {
        let taken = Set(players.players.map(\.name))
        let names = ((players.players.count + 1)...).lazy.map { String(localized: "Player \($0)") }
        return names.first { !taken.contains($0) }!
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
    @Environment(PlayersModel.self) private var players: PlayersModel?

    var body: some View {
        SettingsForm {
            PageLink("Game Defaults") { SettingsView(model: app.settings(for: nil)) }
            PageLink("Appearance") { AppearanceView(model: app.appearance) }
            PageLink("Notifications") { NotificationsView(model: app.notifications(), bells: app.identity.isOnline ? app.bells : nil) }
            PageLink("Permissions") { PermissionsView(model: app.permissions) }
            if app.callTests.isOffered || app.identity.burrow != nil {
                PageLink("Calls") { CallTestsView(tests: app.callTests, burrow: app.identity.burrow) }
            }
            if let amiibo = app.amiibo() {
                PageLink("amiibo") { AmiiboView(model: amiibo) }
            }
            PageLink {
                SettingsForm {
                    if let sync = app.saveSync { SaveSyncRows(model: sync) }
                    AllSavesSection()
                }
                .navigationTitle("Saves")
            } label: {
                if app.saveSync?.isNotSetUp == true {
                    LabeledContent("Saves") { Text("Not Set Up") }
                } else {
                    Text("Saves")
                }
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
            PageLink("Licenses") { LicensesView() }
            if let players {
                AsyncButton(players.guideWaits ? "Continue Setup" : "Show Setup Guide") { await players.showGuide() }
                    .controllerFocus()
            }
        }
        .navigationTitle("Settings")
    }
}
