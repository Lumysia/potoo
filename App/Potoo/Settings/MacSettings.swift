#if os(macOS)
import PotooAppModel
import PotooInterface
import PotooUpdates
import SwiftUI

struct MacSettings: View {
    let players: PlayersModel
    let updates: AppUpdates?
    @State private var chosen = Pane.general

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Pane?>(get: { shown }, set: { if let pane = $0 { chosen = pane } })) {
                ForEach(panes, id: \.self) { pane in
                    Label(pane.title, systemImage: pane.symbol)
                }
            }
            .navigationSplitViewColumnWidth(PresentationSize.settingsSidebarWidth)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            NavigationStack {
                page.controllerFocusGroup()
            }
            .id(shown)
            .environment(players.app)
        }
        .settingsWindowSize()
        .controllerPanes(Binding(get: { shown }, set: { chosen = $0 }), in: panes)
        .choicePanelHost()
        .environment(players)
        .environment(players.pictures)
    }

    /// The chosen pane, or the first while the player who plays has no such pane.
    private var shown: Pane { panes.contains(chosen) ? chosen : .general }

    private var panes: [Pane] {
        var panes: [Pane] = [.general, .games, .notifications, .permissions, .storage]
        if let app = players.app {
            if app.callTests.isOffered || app.identity.burrow != nil { panes.insert(.calls, at: 4) }
            if app.systemFiles() != nil { panes.append(.console) }
            if app.gameSigning != nil { panes.append(.signing) }
            if app.amiibo() != nil { panes.append(.amiibo) }
            if app.identity.burrow != nil { panes.append(.network) }
        }
        return panes
    }

    @ViewBuilder
    private var page: some View {
        switch shown {
        case .general: MacGeneralSettings(players: players, updates: updates)
        case .storage: GamesLocationSettings(model: players.gamesLocation, players: players)
        default:
            if let app = players.app {
                page(of: app).id(ObjectIdentifier(app))
            } else {
                PlayerSettingsUnavailable(phase: players.phase)
                    .navigationTitle(Text(shown.title))
            }
        }
    }

    @ViewBuilder
    private func page(of app: AppModel) -> some View {
        switch shown {
        case .general, .storage: EmptyView()
        case .games: SettingsView(model: app.settings(for: nil))
        case .notifications: NotificationsView(model: app.notifications(), ringing: app.identity.isOnline ? app.ringing : nil)
        case .permissions: PermissionsView(model: app.permissions)
        case .calls: CallTestsView(tests: app.callTests, burrow: app.identity.burrow)
        case .console: if let files = app.systemFiles() { ConsoleFilesView(model: files) }
        case .signing: if let signing = app.gameSigning { GameSigningView(model: signing) }
        case .amiibo: if let amiibo = app.amiibo() { AmiiboView(model: amiibo) }
        case .network: if let burrow = app.identity.burrow { NetworkView(model: app.network(on: burrow)) }
        }
    }

    private enum Pane: Hashable {
        case general, games, notifications, permissions, calls, storage, console, signing, amiibo, network

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .games: "Game Defaults"
            case .notifications: "Notifications"
            case .permissions: "Permissions"
            case .calls: "Calls"
            case .storage: "Storage"
            case .console: "Console Files"
            case .signing: "Game Signing"
            case .amiibo: "amiibo"
            case .network: "Network"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .games: "gamecontroller"
            case .notifications: "bell.badge"
            case .permissions: "hand.raised"
            case .calls: "phone"
            case .storage: "internaldrive"
            case .console: "externaldrive"
            case .signing: "signature"
            case .amiibo: "dot.radiowaves.left.and.right"
            case .network: "network"
            }
        }
    }
}

private struct MacGeneralSettings: View {
    let players: PlayersModel
    let updates: AppUpdates?
    @State private var host: ThisMacHostModel?

    var body: some View {
        SettingsForm {
            AccentColorRow()
            if UpdateOffer.running != .none { UpdatesSections(updates: updates) }
            if let host { ThisMacEngineUpdates(model: host) }
        }
        .navigationTitle("General")
        .failureAlert(Binding(get: { host?.failure }, set: { host?.failure = $0 }))
        .task {
            host = players.thisMac()
            await host?.follow()
        }
    }
}

private struct PlayerSettingsUnavailable: View {
    let phase: PlayersModel.Phase

    var body: some View {
        switch phase {
        case .opening, .ready:
            ProgressView()
        case .choosing:
            ContentUnavailableView("Who’s Playing?", systemImage: "person.2", description: Text("Choose who plays, and their settings show here."))
        case .movingGames:
            ContentUnavailableView("Games Are Moving", systemImage: "externaldrive", description: Text("These settings come back when the move is done."))
        case .removingData:
            ProgressView("Removing Potoo Data…")
        case .failed(let reason):
            StartFailure(reason: reason)
        }
    }
}

struct MacSettingsStarting: View {
    let failure: Reason?

    var body: some View {
        Group {
            if let failure {
                StartFailure(reason: failure)
            } else {
                ProgressView()
            }
        }
        .settingsWindowSize()
    }
}
#endif
