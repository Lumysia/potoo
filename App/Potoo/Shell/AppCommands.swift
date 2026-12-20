import PotooAppModel
import SwiftUI

struct AppCommands: Commands {
    @FocusedValue(AppModel.self) private var app

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Moment") { app?.open(.newMoment) }
                .keyboardShortcut("n")
                .disabled(app == nil)
            Button("Add Game…") { app?.open(.addGame) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(app?.services.isAvailable(.buildHosts) != true)
            Button("Add Friend…") { app?.open(.addFriend) }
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
