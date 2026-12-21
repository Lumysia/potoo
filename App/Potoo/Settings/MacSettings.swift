#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

/// The Mac's Settings window. Its panes stay put whatever the app is doing, as Apple asks of a
/// settings window: a pane that belongs to the player who plays says why it's empty while no
/// player's part is open, and Storage shows a move of the games where it was started. The window
/// takes the size of the pane in front.
struct MacSettings: View {
    let players: PlayersModel

    var body: some View {
        TabView {
            Tab("Games", systemImage: "gamecontroller") {
                pane {
                    if let app = players.app {
                        SettingsView(model: app.settings(for: nil))
                            .environment(app)
                    } else {
                        PlayerSettingsUnavailable(phase: players.phase)
                    }
                }
            }
            Tab("Appearance", systemImage: "paintpalette") {
                pane {
                    if let app = players.app {
                        AppearanceView(model: app.appearance)
                    } else {
                        PlayerSettingsUnavailable(phase: players.phase)
                    }
                }
            }
            Tab("Storage", systemImage: "internaldrive") {
                pane { GamesLocationSettings(model: players.gamesLocation, moving: players.moving) }
            }
            if let app = players.app {
                if let console = app.systemFiles() {
                    Tab("Console", systemImage: "externaldrive") {
                        pane { ConsoleFilesView(model: console).environment(app) }
                    }
                }
                if let amiibo = app.amiibo() {
                    Tab("amiibo", systemImage: "dot.radiowaves.left.and.right") {
                        pane { AmiiboView(model: amiibo).environment(app).fillsPresentationHeight() }
                    }
                }
                if let burrow = app.identity.burrow {
                    Tab("Network", systemImage: "network") {
                        pane { NetworkView(model: app.network(on: burrow)).environment(app) }
                    }
                }
            }
        }
        .environment(players)
        .environment(players.pictures)
        .chosenAccent(players.app?.appearance)
    }

    private func pane<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        NavigationStack(root: page)
            .settingsPaneSize()
    }
}

/// What a pane of the player who plays shows while no player's part is open.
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
        case .failed(let reason):
            StartFailure(reason: reason)
        }
    }
}

/// The Settings window before the app has started: the same window, waiting or saying why it
/// couldn't start.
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
