#if os(macOS)
import PotooAppModel
import PotooInterface
import PotooUpdates
import SwiftUI

struct MacSettings: View {
    let players: PlayersModel
    let updates: AppUpdates?
    @State private var shown = Pane.games

    var body: some View {
        TabView(selection: $shown) {
            Tab("Games", systemImage: "gamecontroller", value: Pane.games) {
                pane {
                    if let app = players.app {
                        SettingsView(model: app.settings(for: nil))
                            .environment(app)
                    } else {
                        PlayerSettingsUnavailable(phase: players.phase)
                    }
                }
            }
            Tab("Appearance", systemImage: "paintpalette", value: Pane.appearance) {
                pane {
                    if let app = players.app {
                        AppearanceView(model: app.appearance)
                    } else {
                        PlayerSettingsUnavailable(phase: players.phase)
                    }
                }
            }
            Tab("Notifications", systemImage: "bell.badge", value: Pane.notifications) {
                pane {
                    if let app = players.app {
                        NotificationsView(model: app.notifications(), ringing: app.identity.isOnline ? app.ringing : nil)
                    } else {
                        PlayerSettingsUnavailable(phase: players.phase)
                    }
                }
            }
            Tab("Permissions", systemImage: "hand.raised", value: Pane.permissions) {
                pane {
                    if let app = players.app {
                        PermissionsView(model: app.permissions)
                    } else {
                        PlayerSettingsUnavailable(phase: players.phase)
                    }
                }
            }
            if let app = players.app, app.callTests.isOffered || app.identity.burrow != nil {
                Tab("Calls", systemImage: "phone", value: Pane.calls) {
                    pane { CallTestsView(tests: app.callTests, burrow: app.identity.burrow).environment(app) }
                }
            }
            Tab("Storage", systemImage: "internaldrive", value: Pane.storage) {
                pane { GamesLocationSettings(model: players.gamesLocation, players: players) }
            }
            if let app = players.app {
                if let console = app.systemFiles() {
                    Tab("Console", systemImage: "externaldrive", value: Pane.console) {
                        pane { FeaturePage.consoleFiles(console).environment(app) }
                    }
                }
                if let signing = app.gameSigning {
                    Tab("Signing", systemImage: "signature", value: Pane.signing) {
                        pane { FeaturePage.gameSigning(signing).environment(app) }
                    }
                }
                if let amiibo = app.amiibo() {
                    Tab("amiibo", systemImage: "dot.radiowaves.left.and.right", value: Pane.amiibo) {
                        pane { FeaturePage.amiibo(amiibo).environment(app).fillsPresentationHeight() }
                    }
                }
                if let burrow = app.identity.burrow {
                    Tab("Network", systemImage: "network", value: Pane.network) {
                        pane { NetworkView(model: app.network(on: burrow)).environment(app) }
                    }
                }
            }
            if UpdateOffer.running != .none {
                Tab("Updates", systemImage: "arrow.down.circle", value: Pane.updates) {
                    pane { UpdatesSettings(updates: updates) }
                }
            }
        }
        .controllerPanes($shown, in: panes)
        .choicePanelHost()
        .environment(players)
        .environment(players.pictures)
    }

    private var panes: [Pane] {
        var panes: [Pane] = [.games, .appearance, .notifications, .permissions, .storage]
        if let app = players.app {
            if app.callTests.isOffered || app.identity.burrow != nil { panes.insert(.calls, at: 4) }
            if app.systemFiles() != nil { panes.append(.console) }
            if app.gameSigning != nil { panes.append(.signing) }
            if app.amiibo() != nil { panes.append(.amiibo) }
            if app.identity.burrow != nil { panes.append(.network) }
        }
        if UpdateOffer.running != .none { panes.append(.updates) }
        return panes
    }

    private func pane<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        NavigationStack {
            page().controllerFocusGroup()
        }
        .settingsPaneSize()
    }

    private enum Pane: Hashable {
        case games, appearance, notifications, permissions, calls, storage, console, signing, amiibo, network, updates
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
        .settingsPaneSize()
    }
}
#endif
