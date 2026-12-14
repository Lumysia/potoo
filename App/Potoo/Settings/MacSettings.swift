#if os(macOS)
import PotooAppModel
import SwiftUI

struct MacSettings: View {
    let app: AppModel

    var body: some View {
        TabView {
            Tab("Games", systemImage: "gamecontroller") {
                NavigationStack { SettingsView(model: app.settings(for: nil)) }
            }
            if let host = app.thisMacHost() {
                Tab("Build Host", systemImage: "hammer") {
                    NavigationStack { BuildHostSettings(model: host) }
                }
            }
            if let burrow = app.identity.burrow {
                Tab("Network", systemImage: "network") {
                    NavigationStack { NetworkView(model: app.network(on: burrow)) }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 420)
    }
}
#endif
