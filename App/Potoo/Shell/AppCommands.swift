import PotooAppModel
import SwiftUI
#if os(macOS)
import PotooUpdates
#endif

struct AppCommands: Commands {
    @FocusedValue(AppModel.self) private var app
    let players: PlayersModel?
    #if os(macOS)
    let updates: AppUpdates?
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some Commands {
        #if os(macOS)
        CommandGroup(after: .appInfo) {
            if let updates {
                Button("Check for Updates…") { updates.check() }
                    .disabled(!updates.canCheck)
            }
            Button("Licenses") { openWindow(id: LicensesView.id) }
        }
        CommandGroup(after: .appSettings) {
            Button(players?.guideWaits == true ? "Continue Setup" : "Show Setup Guide") { Task { await players?.showGuide() } }
                .disabled(app == nil || players?.guide != nil)
        }
        #endif
        CommandGroup(replacing: .newItem) {
            Button("New Post") { app?.open(.newMoment) }
                .keyboardShortcut("n")
                .disabled(app == nil)
            Button("Add Friend…") { app?.open(.addFriend(nil)) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(app == nil)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Toggle(section.title, isOn: Binding(get: { app?.section == section }, set: { _ in app?.open(.section(section)) }))
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    .disabled(app == nil)
            }
            Divider()
            Button("Show Downloads") { app?.open(.downloads) }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(app?.downloads.tasks.isEmpty != false)
            Button("Build Hosts") { app?.open(.buildHosts) }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(app == nil)
            Divider()
        }
        CommandMenu("Game") {
            if let app, let game = app.currentGame {
                GameMenu(game: game, primary: GameActions(app: app))
            } else {
                Text("No Game Selected")
            }
        }
    }
}
