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
                    Button("Set Up Online Identity") { identity.begin() }
                        .buttonStyle(.borderedProminent)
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

    var body: some View {
        List {
            Section {
                ForEach(burrow.identity.devices.all) { device in
                    HStack {
                        Label(device.name, systemImage: "desktopcomputer.and.iphone")
                        Spacer()
                        if device.isThisDevice {
                            Text("This Device").foregroundStyle(.secondary)
                        } else if device.isKeeper {
                            Text("Main Device").foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Devices")
            } footer: {
                Text("Your main device approves new devices and can remove them.")
            }
        }
    }
}
