import PotooAppModel
import SwiftUI

struct AppearanceView: View {
    @Bindable var model: AppearanceModel

    var body: some View {
        SettingsForm {
            Section {
                PaletteChoice("Accent Color", choices: AccentTheme.allCases, chosen: Binding(get: { model.accent }, set: { theme in Task { await model.choose(theme) } }), name: \.name) { theme in
                    Image(systemName: "circle.fill").tint(theme.swatch)
                }
            } header: {
                Text("Accent Color")
            } footer: {
                #if os(macOS)
                Text("Default uses the accent color chosen in System Settings. Your choice follows you to every device you play on.")
                #else
                Text("Your choice follows you to every device you play on.")
                #endif
            }
        }
        .navigationTitle("Appearance")
        .failureAlert($model.failure)
    }
}
