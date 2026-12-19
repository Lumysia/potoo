#if os(macOS)
import PotooAppModel
import SwiftUI

struct MacSettings: View {
    let app: AppModel
    let players: PlayersModel

    var body: some View {
        TabView {
            Tab("Games", systemImage: "gamecontroller") {
                NavigationStack { SettingsView(model: app.settings(for: nil)) }
            }
            Tab("Storage", systemImage: "internaldrive") {
                NavigationStack { GamesLocationSettings(model: players.gamesLocation) }
            }
            if let host = app.thisMacHost() {
                Tab("Build Host", systemImage: "hammer") {
                    NavigationStack { BuildHostSettings(model: host) }
                }
            }
            if let console = app.systemFiles() {
                Tab("Console", systemImage: "externaldrive") {
                    NavigationStack { ConsoleFilesView(model: console) }
                }
            }
            if let amiibo = app.amiibo() {
                Tab("amiibo", systemImage: "dot.radiowaves.left.and.right") {
                    NavigationStack { AmiiboView(model: amiibo) }
                }
            }
            if let burrow = app.identity.burrow {
                Tab("Network", systemImage: "network") {
                    NavigationStack { NetworkView(model: app.network(on: burrow)) }
                }
            }
        }
        .windowSize()
    }
}
#endif
