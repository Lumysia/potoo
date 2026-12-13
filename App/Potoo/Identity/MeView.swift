import PotooAppModel
import SwiftUI
import class BurrowCore.Burrow

struct MeView: View {
    let identity: IdentityModel
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let burrow = identity.burrow {
                OnlineMeView(burrow: burrow)
            } else {
                ContentUnavailableView {
                    Label("Playing on This Device", systemImage: "person.crop.circle.badge.plus")
                } description: {
                    Text("Your games, settings and iCloud saves work as they are. Create an online identity to add friends, play together and use build hosts.")
                } actions: {
                    if identity.isAvailable {
                        Button("Set Up Online Identity") { identity.begin() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Text("Online play with friends arrives in a later version of Potoo.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Me")
        #if !os(macOS)
        .toolbar {
            ToolbarItem {
                NavigationLink {
                    SettingsHome(app: app)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        #endif
    }
}

struct SettingsHome: View {
    let app: AppModel

    var body: some View {
        List {
            NavigationLink("Game Defaults") { SettingsView(model: app.settings(for: nil)) }
            if let burrow = app.identity.burrow {
                NavigationLink("Network") { NetworkView(model: app.network(on: burrow)) }
            }
        }
        .navigationTitle("Settings")
    }
}

private struct OnlineMeView: View {
    let burrow: Burrow
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                LabeledContent("Friend Code") {
                    Text(verbatim: burrow.identity.me.friendCode.description)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                NavigationLink {
                    DevicesView(model: app.devices(on: burrow))
                } label: {
                    LabeledContent("Devices and Hosts", value: burrow.identity.devices.all.count.formatted())
                }
            }
        }
    }
}
