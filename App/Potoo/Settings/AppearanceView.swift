import PotooAppModel
import SwiftUI

struct AppearanceView: View {
    @Bindable var model: AppearanceModel

    var body: some View {
        SettingsForm {
            #if os(macOS)
            Section {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension") {
                    Link("Open Appearance Settings…", destination: url)
                }
            } header: {
                Text("Accent Color")
            } footer: {
                Text("On a Mac, Potoo uses the accent color chosen in System Settings, like the apps that come with it. The color you choose on iPhone or iPad stays on those devices.")
            }
            #else
            Section {
                PaletteChoice("Accent Color", choices: AccentTheme.allCases, chosen: Binding(get: { model.accent }, set: { theme in Task { await model.choose(theme) } }), name: \.name) { theme in
                    Image(systemName: "circle.fill").tint(theme.swatch)
                }
            } header: {
                Text("Accent Color")
            } footer: {
                Text("Your choice follows you to every iPhone and iPad you play on.")
            }
            #endif
        }
        .navigationTitle("Appearance")
        .failureAlert($model.failure)
    }
}
